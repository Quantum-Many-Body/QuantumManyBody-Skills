# Slurm, resources, numerical backends, and recovery

This reference is scheduler-neutral. Replace every placeholder with values authorized for the current cluster. Node names, partitions, accounts, job IDs, and research-specific resource values from previous campaigns are intentionally omitted.

## 1. Submission layout and Julia depot isolation

Use absolute driver paths and pass the job directory as a quoted positional argument:

```bash
sbatch --parsable --chdir="$JOB_DIR" [resource overrides] \
    "$JOB_DIR/state.slurm" "$JOB_DIR"
```

Put Slurm stdout/stderr in `<JOB_DIR>/output/`. `--chdir` determines where relative `#SBATCH -o output/...` and `-e output/...` resolve; `srun --chdir` only changes the step's working directory. If submitting without `sbatch --chdir`, provide absolute `--output` and `--error` paths.

A robust step template is:

```bash
set -euo pipefail
JOB_DIR=${1:?absolute job directory required}
cd "$JOB_DIR"
mkdir -p output
: "${JULIA_THREADS:?set Julia thread count}"
: "${SCRATCH_ROOT:?set private scratch root}"
: "${SHARED_DEPOT:?set shared read-only depot}"
export JULIA_DEPOT_PATH="${SCRATCH_ROOT}/julia_depots/${SLURM_JOB_NAME}_${SLURM_JOB_ID}:${SHARED_DEPOT}"
export OMP_NUM_THREADS=${OMP_NUM_THREADS:-1}
export MKL_NUM_THREADS=${MKL_NUM_THREADS:-1}
export OPENBLAS_NUM_THREADS=${OPENBLAS_NUM_THREADS:-1}
export MKL_DYNAMIC=FALSE
export KMP_BLOCKTIME=0
export JULIA_EXCLUSIVE=1
srun -n 1 -c "$SLURM_CPUS_PER_TASK" --chdir="$JOB_DIR" \
    julia -t "$JULIA_THREADS" "$JOB_DIR/state.jl" "${STATE:?state ID required}"
```

Use a job-private depot for writes and a shared depot only for reads. Concurrent precompilation into a shared compiled cache has caused cache corruption and SIGSEGV/exit 139 across independent jobs. If logs combine exit 139 with “missing from the cache” warnings, quarantine only the implicated package's compiled-cache directory and let a healthy job rebuild it. Do not repeatedly rerun into the same suspect cache.

`sbatch --export` splits values on commas. Never pass a comma-containing path through `--export=ALL,JOB_DIR=...`; it can be truncated and silently turn a resume into a fresh start. Pass such paths as quoted script arguments or hardcode them in the driver. Quote parentheses and spaces carefully in SSH/rsync commands as well.

Command-line `sbatch` options override `#SBATCH` directives. Treat script defaults as placeholders and explicitly set partition, node constraints, CPUs, memory, and walltime for each submission.

## 2. Node selection

Before accepting `PENDING`, sweep all partitions/nodes that the current user is authorized to use. A pending job with a feasible idle node elsewhere is a placement problem, not proof of a resource shortage. Recheck live capacity at migration time because snapshots become stale quickly.

```bash
sinfo -N -o '%12N %12P %14T %8c %24C'
scontrol show node <NODE>  # inspect CPUAlloc, CPUTot, RealMemory, AllocMem, features, and state
```

Do not submit to a node marked `IDLE+DRAIN` or otherwise unavailable.

Use the current project's priority policy, typically:

1. authorized group nodes with suitable capacity and the required account/QOS;
2. public CPU partitions;
3. other authorized, sufficiently modern CPU nodes.

On group nodes, use the authorized account and high-priority QOS when required. Do not carry that QOS to partitions where it is invalid. If preemption is part of local policy, verify that the job actually starts and track owner preemptions on borrowed nodes. Never use GPU queues for CPU-only work unless that execution mode has been explicitly validated.

Compare CPU generation, memory bandwidth, and measured update/slice time rather than theoretical FLOPS or core count alone. Avoid old or previously pathological nodes identified by the current project, but do not globally exclude good CPUs merely because their memory per core is low; buy memory with additional cores when appropriate.

Give a newly submitted job one scheduler cycle, typically 3–5 minutes, before declaring a placement failure. `sbatch --test-only` is only a fit check; actual `squeue` state is authoritative. `Priority` and `Resources` pending have different causes and should not be treated identically.

## 3. Memory-aware allocation

For every state, ground-state, overlap, or correlation submission:

```text
memory_per_core_MB = min(DefMemPerCPU_MB, floor(RealMemory_MB / CPUTot))
required_cores = ceil(required_peak_memory_MB / memory_per_core_MB)
requested_mem_MB = required_cores × memory_per_core_MB
```

Request integer MB with `--mem="${requested_mem_MB}M"` unless local policy intentionally uses whole-node memory. Also inspect `RealMemory - AllocMem`, including foreign jobs and every job assigned in the same batch. Leave roughly 10–25% headroom depending on workload variability.

Memory is coupled to core count. Reducing only `--mem` while keeping the same cores usually wastes bundled headroom; reducing cores can reduce the maximum requestable memory. For DMRG, choose the minimum cores that safely supply the measured peak plus headroom, then take the corresponding full memory allocation. Keep threads within cores.

Use `sstat` on the actual compute step (often `.0`) and `sacct` to measure peak RSS:

```bash
sstat -j <JOB_ID> --format=JobID,AveCPU,MaxRSS,MaxVMSize,NTasks
sacct -j <JOB_ID> --format=JobID,State,AllocCPUS,ReqMem,MaxRSS,Elapsed,ExitCode
```

Short or failed jobs can report unusable `MaxRSS`; corroborate with logs and runtime measurements.

### Workload-specific memory lessons

- **Large-D DMRG**: MPS environments dominate, and per-worker buffers also grow with Julia thread count. Excessive threads have caused OOM even when the same state fit with fewer threads. Peak memory can grow during late/tail sweeps, so do not size only from an early sweep.
- **TDVP state**: estimate from charged/source-MPS peak RSS, including startup and temporary allocations. Ground-state size is only a reference. Stable TDVP1 usage is often much smaller than charged-state preparation or direct-construction peaks.
- **TDVP1 right-sizing**: during an intentional optimization, recent stable RSS plus modest headroom may be used to reduce cores/memory below an older oversized request. This is separate from OOM recovery.
- **OOM recovery**: after confirmed OOM, request approximately 1.3–1.5 times the observed peak, rounded practically, and never below the previous allocation. If `MaxRSS` is implausible or missing, use a conservative increase based on the known workload.
- **Overlap**: measure independently; large campaigns can require well over 100 GiB even with moderate Julia threading. Reducing Julia threads can lower memory, but validate throughput afterward.
- **Static correlators**: inner products do not build DMRG-style environments. Serial runs need roughly the checkpoint plus temporaries; parallel runs add per-worker buffers that can dominate. If memory is tight, reduce Julia threads while retaining cores and their memory quota.

`--mem=0` or `--exclusive` means whole-node resources on many clusters and is inappropriate for small independent partial-node jobs. Use it only when the job genuinely should own the node and local CPU/memory gates are satisfied.

## 4. BLAS and numerical correctness

Affected bundled OpenBLAS releases, including versions around 0.3.29–0.3.30, returned silently wrong results when multithreaded `dgemm` was entered concurrently from at least two Julia threads. Threaded Hamiltonians can create exactly this call pattern. Treat `JULIA_THREADS ≥ 2` together with `BLAS_THREADS ≥ 2` on an affected bundled OpenBLAS as numerically unsafe on both AMD and Intel.

| Backend/configuration | Guidance |
|---|---|
| Affected bundled OpenBLAS, `BLAS_THREADS=1` | Safe configuration used in production; performance depends on Julia threading and workload |
| One Julia thread × multiple affected OpenBLAS threads | Avoids that particular race, but environment rebuilds can be impractically slow |
| MKL | Validated safe when loaded before numerical work; common default on Intel and useful on AMD |
| OpenBLAS with the upstream race fix, e.g. a validated 0.3.33-series library | Safe in controlled tests; validate the exact library and forwarding setup before production |
| AOCL | Correct in tests but was order-of-magnitude slower on a large-D SVD/gauge-heavy path; benchmark before selecting |
| Custom OpenBLAS-OMP builds | Correctness alone does not guarantee acceptable resume/rebuild performance |
| OpenBLAS `USE_LOCKING` build | Did not fix the observed concurrent-GEMM race; do not treat it as a remedy |

For a validated replacement OpenBLAS, forward before any BLAS call:

```julia
LinearAlgebra.BLAS.lbt_forward(ENV["LBT_FORWARD"]; clear=true)
```

Set `LBT_FORWARD` to the exact validated library path in an environment-guarded block. Check `BLAS.get_config()` and run independent multiplication and LAPACK-solve checks before using it in production.

Typical production choices are MKL with a moderate Julia×BLAS layout, or affected OpenBLAS with one BLAS thread and multiple Julia threads. Load the selected backend before numerical work; for example, an environment-guarded `USE_MKL=1` branch should execute `using MKL` first. Do not copy exact historical thread counts; scale to the current model and node. Large-D tests showed that filling/symmetry-block structure can change update time by an order of magnitude, so compare backends on the same physical workload and over several updates/slices.

A whole-node DMRG driver may use `numactl --interleave=all` after validating the local NUMA policy. Do not apply that whole-node NUMA assumption indiscriminately to small partial-node allocations.

Watch for V-shaped energy spikes, large adjacent-bond energy jumps, or increasing sweep energy. These can indicate the BLAS race or another numerical problem and require investigation, not a blind retry.

## 5. AOCL and package installation

When evaluating AOCL, prefer the registered `AOCL.jl` package, which routes Julia through AOCL using `libblastrampoline`. Load `using AOCL` in every selected state/overlap process (the established driver switch is `USE_AOCL=1`). Keep BLAS threading at one unless a separate validated experiment says otherwise.

- Use an accessible Julia package mirror configured for the current institution, or the default `pkg.julialang.org` server when compute nodes can reach it.
- For isolated installation tests, set a test-local `JULIA_DEPOT_PATH`.
- Back up and diff `Project.toml` and `Manifest.toml` before modifying a shared environment.
- Validate installation in a separate small job rather than repeatedly running `Pkg.add` after a timeout.
- Verify `LinearAlgebra.BLAS.get_config()` reports the intended library (for AOCL, `libaocl`), then test matrix multiplication and a LAPACK solve against references.
- A system `aocl/2.2` module was not validated for Julia in the original tests. Do not directly link a system AOCL module without resolving LP64/ILP64 interfaces and runtime dependencies.
- Do not select AOCL from one adjacent-slice timing; compare against suitable Intel/MKL capacity over a representative workload.

Empty or buffered logs during initial precompilation can be normal. Inspect the process, depot, `.err`, CPU, and checkpoint mtime before concluding Julia is missing or the job is stalled.

## 6. Monitoring integrity and recovery

Every monitoring round must reconcile exactly one live job per unfinished state, no missing states, and no unexpected active states. Use `squeue --me` plus campaign-specific job names and check `RUNNING`, `PENDING`, `SUSPENDED`, `PREEMPTED`, `OUT_OF_MEMORY`, `FAILED`, `TIMEOUT`, and `CANCELLED` states with `sacct`.

Hard rules:

- Map job ID to state from the job name or that state's own `[state N]` log line. Never use memory or submission order.
- Use `scancel <JOB_ID>` only after explicit cancellation authorization and exact mapping verification.
- After every cancel/resubmit batch, enumerate every cancelled state and tick off its replacement immediately.
- Verify cancellation actually reached `CANCELLED` before resubmitting; a stalled job can survive a mis-targeted cancellation and create a duplicate.
- Confirm the latest checkpoint is plausible, nonempty, recent, and consistent with the log. Existence alone does not prove validity.
- Preserve workdir, Hamiltonian, D, tolerance, time grid, block, operator phases, charged cache, and thread/backend configuration unless the user explicitly changes them.
- After recovery, require the log to show resume from the actual latest completed slice/update and confirm new progress.
- Use at most three recovery attempts for the same failure cause. Change the remedy or ask for review instead of repeating the same failure.

Normal state logs contain `START`, `resume from slice N`, per-slice wall/GC/RSS lines, and finally `DONE state N`. Overlap logs similarly report each completed record. Startup buffering and shared-cache coordination messages are not automatically failures.

### Preemption

Recover confirmed `PREEMPTED` jobs promptly from a valid checkpoint on a suitable node. Keep a per-campaign preemption registry with timestamps. A useful generalized backoff rule is: if a borrowed node preempts the campaign twice within three hours, avoid it for twelve hours, then make it eligible again. Do not permanently blacklist a node for intermittent owner activity. Avoid placing a long overlap consumer on a partition known to preempt it when states need that consumer to remain stable.

### Pending, failure, and OOM

- For `PENDING` over the local notification threshold, inspect reason and estimated start, then find suitable idle capacity following priority policy.
- Do not reduce D, tolerance, walltime, or memory below estimated need merely to force a start. Routine TDVP1 right-sizing based on stable RSS is a separate, explicitly authorized optimization.
- Ordinary `FAILED`, `TIMEOUT`, corrupt/doubtful checkpoints, and unclear errors require diagnosis before resubmission.
- Confirmed OOM requires the previous allocation, actual `MaxRSS`, and OOM log evidence. Increase resources according to the OOM rule above; do not repeat the same allocation blindly.

## 7. Slow-state migration

Campaign length is set by the slowest state. When faster capacity becomes available, migrate at most 2–3 slow states per monitoring round, and only when the destination is genuinely faster with free CPUs and memory.

Before cancellation, verify the latest checkpoint and exact state mapping. Resubmit the same state ID with the same workdir and scientific configuration, then verify `resume from slice N` and improved production. Loss should be at most the incomplete in-flight slice.

Do not migrate states that were just resumed/migrated or are likely to finish within about 40 minutes. Do not churn jobs onto a merely different but equally slow node. Update the campaign registry after every migration.

The same logic applies to overlap if it becomes the tail bottleneck: it resumes from the `meta/pro_*` prefix. Conversely, move overlap away from a fast node when states need that capacity more, provided the destination has enough memory and low preemption risk.
