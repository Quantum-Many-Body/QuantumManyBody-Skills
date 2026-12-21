#!/bin/bash
# Copy to config.local.sh and adapt to the target machine.

export TRIQS_VERSION=${TRIQS_VERSION:-4.0.2}
export TRIQS_WORK_ROOT=${TRIQS_WORK_ROOT:-"$HOME/.triqs/stack/$TRIQS_VERSION"}
export TRIQS_BUILD_ROOT=${TRIQS_BUILD_ROOT:-"$HOME/.cache/triqs-build/$TRIQS_VERSION"}
export TRIQS_PREFIX=${TRIQS_PREFIX:-"$HOME/.local/triqs/$TRIQS_VERSION"}
export TRIQS_CONDA_ENV=${TRIQS_CONDA_ENV:-"$HOME/.conda/envs/triqs-$TRIQS_VERSION"}

export TRIQS_CC=${TRIQS_CC:-gcc}
export TRIQS_CXX=${TRIQS_CXX:-g++}
export TRIQS_FC=${TRIQS_FC:-gfortran}
export TRIQS_MPICC=${TRIQS_MPICC:-mpicc}
export TRIQS_MPICXX=${TRIQS_MPICXX:-mpicxx}
export TRIQS_MPIEXEC=${TRIQS_MPIEXEC:-mpirun}
export TRIQS_MPIEXEC_NUMPROC_FLAG=${TRIQS_MPIEXEC_NUMPROC_FLAG:--np}
# For single-node Intel MPI diagnostics only:
# export I_MPI_FABRICS=shm

# Optional comma-free, whitespace-separated module list. Empty inherits the environment.
export TRIQS_MODULES=${TRIQS_MODULES:-}
export TRIQS_CMAKE_ARGS=${TRIQS_CMAKE_ARGS:-}
export TRIQS_BLAS_VENDOR=${TRIQS_BLAS_VENDOR:-}
export TRIQS_BOOST_ROOT=${TRIQS_BOOST_ROOT:-}
export TRIQS_GMP_ROOT=${TRIQS_GMP_ROOT:-}
export TRIQS_LIBCLANG=${TRIQS_LIBCLANG:-}

export TRIQS_CONDA=${TRIQS_CONDA:-conda}
export TRIQS_CONDA_CHANNEL=${TRIQS_CONDA_CHANNEL:-https://conda.anaconda.org/conda-forge}
export TRIQS_PIP_INDEX=${TRIQS_PIP_INDEX:-https://pypi.org/simple}
export TRIQS_CODELOAD_BASE=${TRIQS_CODELOAD_BASE:-https://codeload.github.com}

export TRIQS_BUILD_JOBS=${TRIQS_BUILD_JOBS:-4}
export TRIQS_TEST_JOBS=${TRIQS_TEST_JOBS:-2}
export TRIQS_COMPONENTS=${TRIQS_COMPONENTS:-"triqs cthyb ctseg hubbardI hartree_fock dftkit dft_tools maxent solid_dmft"}

# Set to 0 to include the upstream machine-sensitive random-SVD MaxEnt comparison.
export TRIQS_ALLOW_MAXENT_SVD_TEST=${TRIQS_ALLOW_MAXENT_SVD_TEST:-1}
