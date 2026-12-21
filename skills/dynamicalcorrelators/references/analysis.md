# Fourier, CPT, and spectral analysis

Use the completed final Green's-function file and its saved physical time grid. Do not start analysis from `meta/pro_*.jld2` alone or infer completion from a running job.

All dimensions below are symbolic: `L` is the number of source positions, `nrec = length(times)`, and `ws` is the chosen frequency grid. Replace `<...>` placeholders with values justified by the current model.

## 1. Local-analysis rule

Run Fourier transforms, CPT numerical analysis, and plotting locally by default. Use HPC for these steps only when the user explicitly requests it. Copy validated final data with `rsync` into local `data/`; keep production workdirs read-only.

Reuse the current project's existing Fourier, CPT, and plotting scripts before writing a new implementation. Locate them by the functions below rather than relying on previous private paths. Preserve the local Julia environment and existing plotting stack. Do not run a full repository test suite on a user's workstation merely to validate one figure.

## 2. Fourier transform

Use the exact TDVP time grid and choose the frequency window, number of points, and broadening from the physics:

```julia
ts = times
ws = range(<WMIN>, <WMAX>, <NOMEGA>)
gfrw = fourier_rw(gfxt, ts, ws; broadentype=(<ETA>, "G"))
Aw = [-tr(gfrw[1:L, 1:L, i]).im for i in axes(gfrw, 3)]
```

For Gorkov, the local-density example above traces the first `L×L` block. For normal state, trace the full `L×L` matrix:

```julia
Aw = [-tr(gfrw[:, :, i]).im for i in axes(gfrw, 3)]
```

Save `gfrw` and `ws` in `data/gfrw_<tag>.jld2`; save `Aw` and `ws` when a local density of states is needed. Use the same physical time grid in evolution and analysis. The frequency reference is the ground-state energy convention used by the calculation.

## 3. Legacy four-file Gorkov assembly

Current complete output needs no legacy assembly. If combining older `gfxt1`–`gfxt4`, preserve the established signs. For an even source count `L`, define:

```julia
h = L ÷ 2
p = 1:h
q = (h+1):L
a = 1:L
b = (L+1):(2L)
gfxt = zeros(ComplexF64, 2L, 2L, nrec)

gfxt[a, p, :] .= gfxt1.G11 .+ gfxt3.G11
gfxt[a, q, :] .= gfxt2.G11 .+ gfxt4.G11
gfxt[a, L .+ p, :] .= gfxt1.G12 .- gfxt3.G12
gfxt[a, L .+ q, :] .= gfxt2.G12 .- gfxt4.G12
gfxt[b, p, :] .= -gfxt1.G21 .+ gfxt3.G21
gfxt[b, q, :] .= -gfxt2.G21 .+ gfxt4.G21
gfxt[b, L .+ p, :] .= gfxt1.G22 .+ gfxt3.G22
gfxt[b, L .+ q, :] .= gfxt2.G22 .+ gfxt4.G22
```

Confirm the legacy family ordering from the old driver before applying this map. Do not use it when the final file already contains the complete Nambu matrix.

## 4. CPT Gorkov expansion

For the established bilayer CPT construction, expand a `2L×2L` cluster Green's function to `4L×4L` with the validated spin/orbital signs:

```julia
N = 2L
p = 1:L
q = (L+1):N
bp = N .+ p
bq = N .+ q
gf = zeros(ComplexF64, 2N, 2N, length(ws))

gf[p, p, :] .= gfrw[p, p, :] / 2
gf[q, q, :] .= gfrw[p, p, :] / 2
gf[bp, bp, :] .= gfrw[q, q, :] / 2
gf[bq, bq, :] .= gfrw[q, q, :] / 2
gf[p, bq, :] .= -gfrw[p, q, :] / 2
gf[q, bp, :] .= gfrw[q, p, :] / 2
gf[bp, q, :] .= gfrw[q, p, :] / 2
gf[bq, p, :] .= -gfrw[p, q, :] / 2
```

Reuse the current project's bilayer unit cell, lattice, Hilbert space, and hopping/onsite terms. Choose pairing fields from the actual model; do not assume universal fractions such as `pz = scz/2` or `px = scx/3`.

```julia
cpt = CPT(unitcell, lattice, hilbert, origiterms, referterms, gf)
k_path = <PROJECT_RECIPROCAL_PATH>
G = singleParticleGreenFunction(cpt, k_path)
A = spectrum(G; select=<PROJECT_ORBITAL_SELECTION>)
```

Save `A` and `ws` in `data/spectra_<tag>.jld2` with key `Akw`. Expected frequency length is `length(ws)`; momentum-point count comes from the actual reciprocal path. All entries must be finite.

## 5. Normal-state CPT differences

The normal overlap output is the retarded electron Green's function with shape `(L, L, nrec)`. There is no Nambu doubling and no `G12/G21/G22` assembly.

- Fourier transform is the same function, but trace the whole `L×L` matrix. Choose the frequency window from the current spectral physics.
- Copy hopping/onsite terms and `intralayer/interlayer/intradifforbits/interdifforbits` amplitudes from the current validated CPT implementation, not from an older script with a different sign convention.
- In the established bilayer convention, the interlayer y-bond `interdifforbits` amplitude is `+1.0` and the x-bond is `-1.0`. Verify this against the current Hamiltonian before reuse.
- Set `referterms = origiterms` for the normal state, with no pairing terms.
- Use `Fock{:f}(2, 1)` per site for two orbitals and one spin species; the Gorkov `Fock{:f}(2, 2)` does not apply.
- Pass the `L×L` array directly with `gf = gfrw / 2` for the SU(2) spin factor.
- Match onsite terms to the ground-state Hamiltonian exactly. For fixed-filling SU2×U1 runs, parameters such as `muz`/`mux` use their bare values without a chemical-potential shift.
- Use `A = spectrum(G)` for the full trace. An orbital `select=` subset is a Gorkov-analysis choice, not a normal-state default.

## 6. SU2×SU2 postprocessing

For `block=:single`, overlap returns `Q`, not the retarded electron-plus-hole combination. Load the saved `phases` and apply:

```julia
GΣ = su2su2_retarded(Q, phases)
Gσ = GΣ / 2
```

Use the same eta-phase convention as the Hamiltonian and source operators. Do not substitute a `:normal` two-family calculation for the complete IROP; that mixes and double-counts channels.

## 7. Plot and final validation

Plot momentum path position on the x-axis and frequency on the y-axis:

```julia
heatmap!(ax, 1:size(A, 2), collect(ws), permutedims(A);
    colormap=:viridis, colorrange=(0, <DATA_DRIVEN_COLOR_MAX>))
lines!(ax, [1, size(A, 2)], [0.0, 0.0];
    color=:white, linestyle=:dash)
```

Reuse the project's high-symmetry tick labels, figure size, colorbar label `A(k, ω)`, and PDF/PNG output convention. Determine color range from the current data, often a high percentile, rather than copying an old fixed value.

Validate:

- final input file, saved `times`, and expected block/shape;
- `ws` read from the saved analysis file, not remembered from a script;
- all `Akw` entries finite and axes oriented correctly;
- zero-energy dashed line and correct high-symmetry labels;
- PDF and PNG were regenerated after the latest edits and the PNG was visually inspected.

After editing a script, rerun both Fourier and CPT steps and check output mtimes. A stale figure from an earlier wrong script can look plausible. Use `rsync` rather than `scp` for final production data, and report the data shape, grid, finite-value checks, and figure paths with the result.
