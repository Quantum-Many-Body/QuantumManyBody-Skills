import os
import sys

import numpy as np
import triqs
from triqs.version import version as triqs_version
from triqs_cthyb.version import version as cthyb_version
from solid_dmft.version import version as solid_dmft_version
from triqs_maxent.version import version as maxent_version
from h5 import HDFArchive
from triqs.gfs import Gf, MeshImFreq, SemiCircular, iOmega_n, inverse
from triqs.operators import n
import triqs.utility.mpi as mpi
import triqs_cthyb
from triqs_cthyb import Solver
import triqs_ctseg
import triqs_hubbardI
import triqs_hartree_fock
import triqs_dftkit
import triqs_dft_tools
from triqs_dft_tools.sumk_dft import SumkDFT
from triqs_dft_tools.sumk_dft_tools import SumkDFTTools
import solid_dmft
import triqs_maxent

out_dir = os.path.abspath(sys.argv[1])
if mpi.is_master_node():
    os.makedirs(out_dir, exist_ok=True)
    print("triqs", triqs_version)
    print("cthyb", cthyb_version)
    print("solid_dmft", solid_dmft_version)
    print("MaxEnt", maxent_version)
    print("DFTTools imports:", SumkDFT.__name__, SumkDFTTools.__name__)
    prefix = os.path.realpath(os.environ["TRIQS_ROOT"])
    modules = (
        triqs,
        triqs_cthyb,
        triqs_ctseg,
        triqs_hubbardI,
        triqs_hartree_fock,
        triqs_dftkit,
        triqs_dft_tools,
        solid_dmft,
        triqs_maxent,
    )
    for module in modules:
        location = os.path.realpath(module.__file__)
        if not location.startswith(prefix + os.sep):
            raise RuntimeError(f"Unexpected import location for {module.__name__}: {location}")
    print("All TRIQS packages imported from the installation prefix: OK")
mpi.barrier()

mesh = MeshImFreq(beta=10.0, statistic="Fermion", n_iw=32)
g = Gf(mesh=mesh, target_shape=[1, 1])
g << SemiCircular(1.0)
if mpi.is_master_node():
    archive = os.path.join(out_dir, "hdf5_smoke.h5")
    with HDFArchive(archive, "w") as ar:
        ar["G"] = g
    with HDFArchive(archive, "r") as ar:
        np.testing.assert_allclose(ar["G"].data, g.data)
    print("HDF5 Green-function round trip: OK")
mpi.barrier()

beta = 5.0
t = 1.0
U = 4.0
solver = Solver(beta=beta, gf_struct=[("up", 1), ("down", 1)], n_iw=64, n_tau=1001)
solver.G_iw << SemiCircular(2 * t)

for iteration in range(2):
    g_paramagnetic = 0.5 * (solver.G_iw["up"] + solver.G_iw["down"])
    for _, g0 in solver.G0_iw:
        g0 << inverse(iOmega_n + U / 2 - t**2 * g_paramagnetic)
    solver.solve(
        h_int=U * n("up", 0) * n("down", 0),
        n_cycles=300,
        length_cycle=50,
        n_warmup_cycles=100,
        random_seed=712367 + mpi.rank,
    )
    for _, giw in solver.G_iw:
        if not np.all(np.isfinite(giw.data)):
            raise RuntimeError("Non-finite Green-function data")
    density = solver.G_iw.total_density()
    if not 0.0 < density.real < 2.0:
        raise RuntimeError(f"Unphysical smoke-test density: {density}")
    if solver.average_sign < 0.5:
        raise RuntimeError(f"Unexpected average sign: {solver.average_sign}")
    if mpi.is_master_node():
        with HDFArchive(os.path.join(out_dir, "dmft_smoke.h5"), "a") as ar:
            ar[f"G_iw-{iteration}"] = solver.G_iw
            ar[f"Sigma_iw-{iteration}"] = solver.Sigma_iw
        print(
            f"DMFT iteration {iteration}: density={density.real:.6f}, "
            f"sign={solver.average_sign:.6f}"
        )
    mpi.barrier()

if mpi.is_master_node():
    print(f"SERIAL/MPI CTHYB + Bethe DMFT smoke test: OK (rank count {mpi.size})")
