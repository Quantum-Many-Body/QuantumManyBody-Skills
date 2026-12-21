---
name: dynamicalcorrelators
description: Use DynamicalCorrelators.jl for DMRG ground states, density/pairing correlations, independent-state TDVP normal/Gorkov/SU2×SU2 calculations, standalone overlap, Slurm checkpoint recovery, numerical-backend safety, memory-aware resource sizing, and Fourier/CPT spectral analysis. Includes generalized operational lessons with private paths, accounts, nodes, job IDs, and research-specific parameters removed.
---

# DynamicalCorrelators.jl workflows

Use this skill for ground-state and dynamical-correlator calculations with `DynamicalCorrelators.jl`. It consolidates DMRG and TDVP operating experience into one shareable, scheduler-neutral guide.

All account names, paths, node names, model parameters, array sizes, time grids, and resource values written as placeholders must be obtained from the current project. Rounded measurements are examples, not defaults. Do not infer a previous user's research parameters from this skill.

## Read the relevant references

- DMRG ground states and static correlations: `references/dmrg.md`
- Independent-state TDVP and standalone overlap: `references/tdvp.md`
- Slurm, memory, BLAS backends, monitoring, and recovery: `references/hpc.md`
- Fourier transforms, CPT, plotting, and validation: `references/analysis.md`

Read the current project's scripts and instructions before changing anything. Local project instructions and the user's explicit scientific settings take precedence over examples here.

## Workflow selection

1. **Ground state (`gs`)**: construct and validate a DMRG state.
2. **Static correlations (optional)**: measure density, pairing, or other ground-state correlators from a consistent checkpoint snapshot.
3. **Dynamical states (`state`)**: run one independent job per time-split state; each constructs its charged/source state if needed and evolves through the full time grid.
4. **Standalone `overlap`**: run exactly one consumer per parameter-set workdir, concurrently with state jobs.
5. **Analysis**: require the completed final Green's-function file, then Fourier transform, construct CPT, and plot. Run analysis and plotting locally by default.

The independent-state architecture has no separate prep stage, Distributed worker pool, ClusterManagers setup, per-node/global master, overlap watermark, or scheduling service. State jobs do not wait for other states or for overlap.

Legacy drivers using `prepare_dcorrelator`, `evolve_dcorrelator`, `overlap_dcorrelator`, or `mode=:distributed` belong to an incompatible workflow. Rewrite them against the current independent-state API rather than mixing architectures.

## Define project-specific inputs explicitly

Use clear local names for all private or project-specific values:

```bash
JOB_DIR=/absolute/path/to/job_directory
WORK_DIR=/absolute/path/to/scratch/workdir
CHARGEDMPS_PATH=/absolute/path/to/charged_cache
ACCOUNT=<SCHEDULER_ACCOUNT>
GROUP_QOS=<AUTHORIZED_GROUP_QOS>
SHARED_DEPOT=/absolute/path/to/read_only_shared_julia_depot
SCRATCH_ROOT=/absolute/path/to/private_scratch
```

Never invent the corresponding physical inputs. Read them from the model and existing drivers:

- Hamiltonian, lattice, symmetry sectors, operators, phases, and filling;
- `U`, `J`, `mu`, pairing fields, `D`, `etol`, and the bond-dimension schedule;
- `times`, `record_indices`, `block`, `n`, and approximation algorithm;
- workdir, charged-state cache, checkpoint, and update-directory paths.

Keep job and scratch directories separate for different parameter sets. Never overwrite another parameter set's checkpoints or results.

## Non-negotiable safety rules

- Preserve scientific inputs during resource changes, migrations, and recovery.
- Do not cancel a production job without user authorization.
- Do not create monitoring cron tasks unless the user explicitly asks for scheduled monitoring.
- Check job-name-to-state mapping from live queue data or that state's own log, never from memory or submission order.
- Before cancellation or recovery, verify a plausible recent checkpoint and confirm that no active replacement exists.
- After every cancel/resubmit batch, immediately verify exactly one live job per unfinished state and no missing states.
- Do not blindly retry ordinary `FAILED`, `TIMEOUT`, corrupt checkpoints, or unclear errors. Read the logs and diagnose first.
- Run exactly one overlap job per workdir. Only overlap deletes old state checkpoints, and it must never delete an uncomputed slice.
- Keep production workdirs read-only during analysis.

## Resource and numerical-safety summary

Measure the actual workload before sizing allocations. The ground-state checkpoint size alone is not a TDVP memory estimate: charged/source states, environments, temporary allocations, Julia threads, and overlap assembly can dominate.

For a Slurm node:

```text
memory_per_core_MB = min(DefMemPerCPU_MB, floor(RealMemory_MB / CPUTot))
required_cores = ceil(required_peak_memory_MB / memory_per_core_MB)
requested_mem_MB = required_cores × memory_per_core_MB
```

Check both free CPUs and `RealMemory - AllocMem` immediately before submission. Do not select nodes by idle-core count alone; also check CPU quality, walltime, features, and preemption rules.

Thread roles differ by workflow:

- DMRG commonly uses coordinated Julia/BLAS threading, with `JULIA_THREADS × BLAS_THREADS ≤ allocated cores` as a sanity bound.
- Independent TDVP states may request extra cores only to obtain memory while keeping Julia threads unchanged. Threads must never exceed cores.
- Static correlators can use extra threads for speed, but per-worker buffers grow with thread count. If memory is tight, reduce threads while retaining the cores that carry the memory allocation.
- Overlap memory must be measured independently. Fewer Julia threads can substantially reduce its footprint.

**Numerical safety:** with Julia's affected bundled OpenBLAS versions, multithreaded BLAS calls entered concurrently from multiple Julia threads can silently return wrong results. Do not run production with both `JULIA_THREADS ≥ 2` and `BLAS_THREADS ≥ 2` on an affected backend. Use a validated MKL configuration, single-threaded BLAS, or a separately validated fixed OpenBLAS. See `references/hpc.md`.

## Checkpoint semantics at a glance

| Workflow | Resume input | Main pitfall |
|---|---|---|
| DMRG | Rolling JLD2 plus its update-level `.updates.d` directory | Changing `truncdims` or losing the update directory can restart the ramp at its first entry and truncate a large-D state |
| TDVP state | Latest `slice_NNNN/state_SSS.jld2` plus charged/source cache | Wrong state mapping or incompatible cache can resume the wrong calculation |
| Overlap | `meta/config.jld2` and contiguous `meta/pro_NNNN.jld2` | Duplicate consumers or mismatched config can corrupt progress semantics |
| Static correlator | Its own correlation checkpoint plus a ground-state snapshot | Mixing a moving ground-state input with an older correlation checkpoint harms reproducibility |

Detailed recovery rules are in the corresponding reference files.

## Completion gates

Do not call a workflow complete merely because a Slurm job left the queue.

- **Ground state**: `COMPLETED`, `DONE`, converged final `|ΔE| ≤ etol`, valid nonempty checkpoint, and sensible energy/filling.
- **TDVP states**: every required state reaches the final time-record index and has `DONE`; no missing or duplicate unfinished state.
- **Overlap**: all expected `pro` files exist and are valid, the overlap job is `COMPLETED` with `DONE`, and the final Green's-function file exists.
- **Analysis**: saved time/frequency grids are correct, arrays have the expected symbolic shape, all entries are finite, sign conventions are validated, and the regenerated PNG/PDF has been inspected.

Report measured filling when it differs from nominal filling. Never silently adjust `mu` or other scientific parameters to make a completion summary look cleaner.
