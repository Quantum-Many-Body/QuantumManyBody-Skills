# DMRG ground states and static correlations

Use project-specific symbols for lattice, filling, interaction strengths, bond dimensions, and tolerances. Previous production values are intentionally generalized; they are not defaults for a new calculation.

## 1. Driver structure

A typical ground-state pair is `gs.jl` plus a Slurm driver. The Julia driver should:

1. Load the validated BLAS backend before numerical work.
2. Construct the exact Hamiltonian and symmetry sector required by the current model.
3. Configure the finite engine consistently:

```julia
configure_finite_engine!(; blas_threads=BLAS_THREADS,
    transformer_threads=1, svd_threaded=true)
set_threaded_hamiltonian!(Threads.nthreads())
```

4. Load `CKPT` if it exists, otherwise initialize the intended random MPS with the project's filling and initial bond dimension.
5. Run the schedule without silently changing physical inputs:

```julia
dmrg2!(ψ, H, truncdims;
    etol=ETOL, max_tailsweeps=MAX_TAILSWEEPS,
    filename=CKPT, updatedir=UPDATE_DIR,
    disk=false, verbose=2)
```

For small models where the established workflow uses direct `dmrg2!`, do not replace it with `dmrg_mix` without a scientific reason. Disk-backed environments are acceptable when supported and when memory requires them, but RAM-backed and disk-backed memory measurements are not interchangeable.

Before starting TDVP states, require `COMPLETED`, a nonempty checkpoint, `DONE`, converged final `ΔE`, and sensible energy and filling.

## 2. Checkpoint and resume semantics

There are two distinct checkpoint layers (see the package's `src/algorithms/dmrg.jl` and `dmrg_checkpoint.jl` for the implementation):

1. **Rolling checkpoint** = `filename` (JLD2), written atomically after each completed sweep. Typical keys are `ψ, E, ΔE, ϵtrunc, D, sweep`. The stored `sweep` and `D` are informational; the driver does not use them to skip schedule stages.
2. **Update-level checkpoint** = `<updatedir>/<basename(filename)>.updates.d/`, containing `meta.bin` and per-site/bond files. It is rewritten after local updates. Metadata fields include `iter`, `dir`, `pos`, `done_sweep`, `E_prev`, `schedule_id = hash(truncdims)`, `nscheduled`, and `nalgs`.

On entry:

- If the update directory is intact and `truncdims` is unchanged, resume at the recorded mid-sweep position or the next schedule stage/tail sweep. A plain unchanged resubmission continues the run.
- If `truncdims` changes in any way, or the update directory is deleted, moved, or emptied, the update metadata is discarded. The run starts at `truncdims[1]` even if the loaded MPS already has a much larger bond dimension.

This creates the central DMRG resume hazard: loading a large-D rolling checkpoint with a fresh update directory and a ramp whose first entry is small can truncate and destroy that state in the first sweep.

### Required rules

- Never change the `truncdims` list between resubmissions of the same run.
- The metadata stores a stage index, not a bond dimension; the D at that index still comes from the current list. This is why list edits invalidate resume metadata.
- If deliberately starting from a rolling checkpoint whose update directory is absent or abandoned, set `truncdims = [D_current_of_checkpoint]`. Read the checkpoint's `D` key when unsure.
- For a genuinely new random-MPS calculation, use the intended full ramp `[D1, D2, ..., Dtarget]`.
- A first entry smaller than the loaded state's current D is destructive. A first entry equal to or larger than current D is safe with respect to bond growth.
- If renaming `filename`, rename its `.updates.d` directory to match the new basename, or the update-level resume state is silently discarded.
- Update-level checkpointing requires `save === true`. `save=false` or history-mode `save=[...]` disables it; do not expect mid-update recovery in those modes.
- A mid-sweep kill loses only the in-flight update. With `disk=false`, environments are rebuilt on resume; `environments reused: 0 left, 0 right` is normal for that path.
- Environment rebuild cost can be large with very few Julia threads. Avoid accidental resume with a drastically smaller thread count, while remembering that more threads also increase memory use.
- After resume, per-sweep `ΔE` can restart at `NaN`. Convergence requires two consecutive sweeps within the same job satisfying `|ΔE| ≤ etol`; tail sweeps then continue at final D up to `max_tailsweeps`.

Before a backend change, rollback, or path change, copy the rolling checkpoint aside with a dated suffix. Keep the update directory untouched unless intentionally abandoning it, in which case apply the single-current-D rule above.

## 3. Resources and numerical health

Ground-state memory is driven by MPS/environment size and also grows with per-thread buffers. Large-D jobs can range from tens to well over 100 GiB depending on model, symmetry blocks, D, and thread count. Late/tail sweeps can exceed early-sweep estimates, so retain meaningful headroom.

Use the memory-driven core-count procedure in `hpc.md`. Choose the minimum cores that safely supply peak memory, take the corresponding memory allocation, and select Julia/BLAS threads within that allocation. Whole-node memory is appropriate only for a job that should own the node.

Historical large-D measurements show:

- excessive Julia threading can cause OOM even when a lower-thread layout fits;
- affected OpenBLAS with one BLAS thread is safe but can be slower than validated MKL;
- validated MKL can be efficient on both AMD and Intel;
- AOCL may be correct yet dramatically slower on SVD/gauge-heavy paths;
- physical filling and symmetry-block structure can change per-update time by an order of magnitude.

These are scaling lessons, not resource defaults. Measure the current model over several updates.

Progress lines generally include L2R/R2L updates, energy, D, `ΔE`, truncation error, and `eig`/`ham`/`gauge` timings. Investigate V-shaped spikes, adjacent-bond energy jumps much larger than normal, or increasing sweep energy. They can indicate the concurrent-BLAS race or another numerical problem.

Completion requires Slurm `COMPLETED`, `DONE`, final `|ΔE| ≤ etol`, and a valid nonempty checkpoint. Report final energy and measured filling only after these checks.

## 4. Density and pairing correlations

Ground-state correlations can be computed from any consistent completed-sweep checkpoint without modifying the running production calculation.

### Snapshot the input

The rolling checkpoint is atomically written but advances with the running job. Copy it aside for a reproducible correlation input:

```bash
cp "$CKPT" "$JOB_DIR/correlation_snapshot_<TAG>.jld2"
```

Verify the expected keys, and match energy/D to the last completed sweep in the production log. Do not mix an old correlation checkpoint with a newer, unrelated ground-state snapshot.

### Correlation driver

A race-free backend pattern is to load the validated MKL backend first and call `BLAS.set_num_threads(1)` before numerical work, including on AMD.

For the established SU2×U1 bilayer workflow:

- Use `number(elt, SU2Irrep, U1Irrep; filling=filling)` for densities; the filling keyword is required for the correct sector convention.
- Use `singlet_dagger(...; side=:L)` and `singlet(...; side=:R)` with the chosen rung/interlayer amplitude for pairing; the established rung convention uses `amplitude=vertical`.
- Define bulk columns away from boundaries, choose a reference column within the bulk, and sweep target columns across the same bulk. This produces distances `r = 0:(n_bulk-1)`.
- Use the current lattice object to determine the number of positions; do not confuse lattice sites with MPS tensor indices when orbitals are internal.

The established checkpointable pattern is:

```julia
plan = CorrelationPlan(...)
add_one_site!(plan, ...)
add_pairing!(plan, ...)
result = correlator(plan;
    parallel=Threads.nthreads(), verbose=2,
    checkpoint=CORRELATION_CHECKPOINT)
```

Use the project's `save_atomic` (temporary-file plus rename) helper for final output. A correlation checkpoint makes timeout/preemption resumable by unchanged resubmission.

### Correlation resources

Correlation inner products do not build DMRG environments. A serial calculation needs roughly checkpoint-sized memory plus temporaries. Parallel calculations add buffers per worker, so a many-thread run can require tens of GiB or substantially more even when the state itself is modest.

Cores purchase both memory and speed. If memory is tight, reduce Julia threads while retaining the core allocation and its memory quota. Do not blindly apply a large-D DMRG memory estimate to a static correlator, and do not reduce cores merely to solve a memory problem caused by excessive thread count.

Cold-depot precompilation can add tens of minutes; prewarm or allow extra walltime. Representative warmed medium-size runs took minutes for one-site measurements and roughly ten minutes for pairing, but the current model must be timed separately. Measure the one-site and pairing phases independently when estimating production walltime.

### Validate and plot

For the established output schema, verify `bulk1/2`, `ref1/2`, `Rpos`, `density_z/x`, `sc_zz_l1/l2`, and `sc_xx_l1/l2` (or the current project's documented equivalents). All entries must be finite, pairing should be real up to numerical noise, and the independently measured total density must match the exact filling. Treat the `r=0` contact term separately from the decay profile.

Copy results with `rsync` to the local `data/` directory. Reuse the current project's plotting implementation for layer-averaged pairing/density plots, log-log decay plots, and power-law fits. `auto_peaks` is useful for exploratory plots; curated `PEAKS`/`PEAKS_OVERRIDE` lists are preferable for publication figures.

Save both PDF and PNG under the project's `result/` directory, inspect the rendered image, and report fitted exponents together with output paths and the exact snapshot used.
