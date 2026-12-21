# Independent-state TDVP and standalone overlap

Use symbolic `L`, `times`, `nrec = length(times)`, `D`, `ETOL`, and project-specific model parameters. The API and checkpoint rules below are general; exact historical lattice sizes, fillings, interactions, bond dimensions, and production time grids are intentionally omitted.

## 1. Scientific invariants

Read the current model and preserve its Hamiltonian, lattice, symmetry sectors, operators, phases, filling, interactions, D, tolerance, time grid, `record_indices`, `n`, and approximation algorithm.

The current independent-state workflow uses:

- `block=:gorkov` for the full Nambu Green's function;
- `block=:normal` for the normal-state retarded Green's function;
- `block=:single` for a single source family, including suitable spin correlations and SU2×SU2 electron IROP.

For `:normal` and `:gorkov`, the annihilation operator `cm` is the fourth positional argument of `dcorrelator_state(gs, H, cp, cm; ...)`. In current source, `:greater`/`:lesser` blocks are removed and `anomalous` is positional, not a keyword.

Normal/Gorkov calculations use `4L` independent states:

- `1:L`: creation bras, backward evolution;
- `L+1:2L`: annihilation bras, backward evolution;
- `2L+1:3L`: creation kets, forward evolution;
- `3L+1:4L`: annihilation kets, forward evolution.

The two blocks share state IDs and differ in what overlap assembles. `:normal` returns the diagonal retarded block; `:gorkov` returns the full Nambu matrix.

Use separate job/scratch directories and charged caches for different parameter sets and incompatible block/operator conventions. Report actual measured filling when it differs from nominal filling; do not silently change chemical potential or other inputs.

## 2. Public API and checkpoint contract

### One-state evolution

```julia
dcorrelator_state(gs, H, cp, cm;
    state=s, block=:gorkov,
    times, workdir, chargedmps_path,
    n=3, approxalg, tdvp1, tdvp2,
    disk=false, verbose=true)
```

The function scans only this state's checkpoints, loads the latest one, and continues. Cancellation loses at most the incomplete in-flight slice. It reuses charged/source-state checkpoints and does not restart from slice zero.

When a project deliberately uses direct charged-state construction, preserve its required approximation switch (for example, a driver-level `APPROXALG=false`) and verify that its log does not contain an unintended `approximate iter` path. Other states may use the project's default approximate charged-state algorithm; do not mix the two configurations accidentally.

### Standalone overlap

```julia
dcorrelator_overlap(workdir;
    gsenergy=E0, gf_path, save=false,
    once=false, poll_interval=30,
    retention=2, overlap_block=16, verbose=true)
```

Overlap reads `meta/config.jld2` and atomic checkpoints, not log messages, to decide readiness. It computes every newly complete slice and atomically writes `meta/pro_NNNN.jld2`.

Run exactly one overlap job per workdir. Only overlap deletes old state checkpoints. With `retention=2`, it retains the latest two checkpoints per state and never deletes an uncomputed slice. No Slurm dependency is required between state and overlap jobs.

### Workdir compatibility

```text
workdir/slice_NNNN/state_SSS.jld2
workdir/meta/config.jld2          # format = 1
workdir/meta/pro_NNNN.jld2
```

When migrating old group jobs, reuse the same workdir and keep `L`, `block`, `times`, `record_indices`, and `n` unchanged. The configuration guard rejects mismatches and existing overlap records are skipped. Create a fresh workdir only when a fresh calculation is intended.

## 3. Production drivers

Use the project's `common_setup.jl` and `model.jl` for scientific inputs. A typical setup loads `gs`, defines source operators, and provides a keyword tuple containing `times`, `n`, `approxalg`, `tdvp2`, `workdir`, `chargedmps_path`, and `disk`.

### `state.jl`

```julia
include("common_setup.jl")
const state = parse(Int, ARGS[1])
println("START state $state | host ", Base.Libc.gethostname(),
        " | Julia threads ", Threads.nthreads(), " | BLAS ", BLAS.get_config())
dcorrelator_state(gs, H, cp, cm;
    state, block=:gorkov, tdvp1=tdvp1,
    dc_kwargs..., verbose=true)
println("DONE state $state")
```

### `overlap.jl`

```julia
include("common_setup.jl")
const gsenergy = expectation_value(gs, H)
gf = dcorrelator_overlap(workdir;
    gsenergy, gf_path, save=false, once=false,
    poll_interval=30, retention=2, overlap_block=16, verbose=true)
mkpath(gf_path)
save(joinpath(gf_path, "gf_xt_gorkov.jld2"), "gf", gf, "times", times)
println("DONE")
```

Use the generic Slurm template in `hpc.md`. Julia thread count is a workload choice and is independent of allocated cores; cores may be increased purely to obtain memory. Keep `julia -t "$JULIA_THREADS"`, not an accidental `-t "$SLURM_CPUS_PER_TASK"` when those values intentionally differ.

Measure charged/source-MPS peak memory, then set `required_cores = ceil(required_peak_memory_MB / memory_per_core_MB)`. Keep startup and temporary-allocation headroom. Four cores or a fixed memory request is not a universal state default.

## 4. Normal-state variant

For a particle-number-conserving normal-state calculation:

- Use the number-conserving Hamiltonian with the exact fixed filling and no pairing fields (`spmz`/`spmx` absent in the established model). A chemical-potential shift is meaningless at fixed particle number; preserve the model's bare onsite convention. The established constructor pattern is `hubbard_bilayer_2band(elt, SU2Irrep, U1Irrep, lattice; ..., filling=filling)`.
- Construct `cp = e_plus(elt, SU2Irrep, U1Irrep; side=:L, filling=filling)` and the matching `cm = e_min(...)`. The `filling` keyword is mandatory for sector consistency.
- Initialize with `randFiniteMPS(elt, SU2Irrep, U1Irrep, length(H); md=<INITIAL_D>, filling=filling)` when starting from a random state.
- Do not replace the density operator with a bare operator lacking the required filling convention; this has caused `SpaceMismatch` during validation.
- Initialize the exact-filling ground state, print measured density as a sanity check, and use direct `dmrg2!` where that is the established small-model workflow.
- Drivers differ only in `block=:normal` and the final output name, e.g. `gf_xt_normal.jld2`. The same `4L` states and checkpoint semantics apply; overlap computes only the diagonal families.
- Expected final shape is `(L, L, nrec)`, with no Nambu doubling.

Small-model measurements often show much lower steady-state memory than large-D production, but this is not a license to copy old core counts. Measure the actual charged state and current symmetry structure.

## 5. Single-family and SU2×SU2 correlations

`:single` returns

```text
Q_ij(t) = -im * exp(im*E0*t) * K_ij(t),
K_ij(t) = <source_i(0)|source_j(t)>.
```

It does not assemble the electron-plus-hole retarded combination. A tensor `op` is shared by all sites; a function `op` is evaluated once per site as `op(phases[i])`.

For SU2×SU2 electron Green's functions, require an exactly SU2×SU2-symmetric Hamiltonian and a charge-SU(2)-singlet ground state. Use identical eta phases in the Hamiltonian and source operators:

```julia
phases = eta_phases(lattice; s=:auto)
Ψ = s -> e_plus(Float64, SU2Irrep, SU2Irrep; side=:L, s=s)

Q = dcorrelator(gs, H, Ψ;
    block=:single, phases, times,
    n=3, approxalg, tdvp1, tdvp2)

GΣ = su2su2_retarded(Q, phases)
Gσ = GΣ / 2
```

The complete IROP already contains creation and annihilation components. Do not pass `Ψ` and its dual as the two operators of `:normal`; that mixes and double-counts channels. The established conversion is

```text
GΣ_ij(t) = (s_i*s_j*Q_ij(t) - conj(Q_ij(t))) / 2.
```

For independent production states, omit `cp, cm`:

```julia
dcorrelator_state(gs, H, Ψ;
    state, block=:single, phases,
    dc_kwargs..., verbose=true)
```

There are `2L` states: `1:L` backward source bras and `L+1:2L` forward source kets. Reconstruct `Ψ` in every state script because the function itself is not serialized; store and reuse the ordinary `phases` array.

Overlap is unchanged and reads `block=:single` from config. It returns `Q`; call `su2su2_retarded(Q, phases)` after loading the completed result.

Never share a workdir between `:single` and `:normal`/`:gorkov`. Use a separate SU2×SU2 charged cache too: cache loading does not validate operator or phases, and single-family cache indices can coincide with creation-family indices. Halving the number of states does not prove per-state memory is halved.

Validate new implementations on a small exactly solvable cluster against exact diagonalization and against direct in-process overlap before production. Require numerical agreement near machine precision for operator/channel identities and a small tolerance appropriate to TDVP truncation for time evolution.

## 6. Logs, monitoring, resume, and migration

State logs live in `output/state_<jobid>.out/.err`; overlap logs in `output/overlap_<jobid>.out/.err`. This architecture has no `worker_logs` or master logs. A normal state log contains:

```text
START state S ...
[state S] resume from slice K
[state S] slice K+1/N ... wall ... GC ... RSS ...
DONE state S
```

Startup stdout may remain buffered until the first slice. During package precompilation/checkpoint loading, inspect `.err`, CPU, MaxRSS, and checkpoint mtime before judging health. Shared-cache “being precompiled by another machine” messages can be normal.

Resume by submitting the same state ID with the same workdir and scientific configuration. No prep job is needed. Confirm no active replacement exists, verify the latest checkpoint, and require the new log to show the actual latest resume position.

Every monitoring round must find exactly one live job per unfinished state and no missing/duplicate state. Map IDs from job names or logs, verify cancellations before resubmission, and rerun the integrity check immediately after every batch.

For confirmed node failure, preemption, or OOM, use valid checkpoints and at most three attempts for the same cause. Read individual `.out` and `.err` first; do not automatically retry unclear failures. Apply the stable-TDVP1 right-sizing and OOM memory rules in `hpc.md` separately.

Migrate only genuinely slow states to genuinely faster nodes with free CPU and memory. Preserve state ID, workdir, thread/backend settings, and scientific inputs. Verify checkpoint before cancellation and resume plus improved slice production afterward. Limit churn and update the campaign registry (for example, the project's `tdvp_jobs.tsv` or equivalent).

## 7. Final success

Retention intentionally deletes old state slices, so do not require every historical checkpoint to remain. Require:

- every state's latest checkpoint reaches `nrec` and its log says `DONE`;
- `meta/pro_0001.jld2` through the final `pro_NNNN.jld2` exist and are valid, with no internal gaps;
- state and overlap jobs are `COMPLETED` with `DONE` logs;
- the final Green's-function file exists and contains finite data with the saved `times` grid;
- shape matches the block: `(2L, 2L, nrec)` for Gorkov, `(L, L, nrec)` for normal, and the documented `Q` shape for single-family output.

Only after these checks should Fourier/CPT analysis begin. See `analysis.md`.
