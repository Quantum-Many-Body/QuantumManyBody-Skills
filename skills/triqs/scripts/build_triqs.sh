#!/bin/bash
# Scheduler-neutral TRIQS build. Run inside an appropriate compute allocation.
set -euo pipefail

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
VERSION=${TRIQS_VERSION:-4.0.2}
ROOT=${TRIQS_WORK_ROOT:-"$HOME/.triqs/stack/$VERSION"}
SRC="$ROOT/sources"
PKG="$ROOT/packages"
BUILD_ROOT=${TRIQS_BUILD_ROOT:-"$HOME/.cache/triqs-build/$VERSION"}
PREFIX=${TRIQS_PREFIX:-"$HOME/.local/triqs/$VERSION"}
ENV=${TRIQS_CONDA_ENV:-"$HOME/.conda/envs/triqs-$VERSION"}
BUILD_JOBS=${TRIQS_BUILD_JOBS:-${SLURM_CPUS_PER_TASK:-4}}
TEST_JOBS=${TRIQS_TEST_JOBS:-2}

if [ -n "${TRIQS_MODULES:-}" ]; then
    if ! command -v module >/dev/null 2>&1; then
        echo 'TRIQS_MODULES is set, but the module command is unavailable.' >&2
        exit 1
    fi
    for module_name in $TRIQS_MODULES; do
        module load "$module_name"
    done
fi

export PYTHONPATH="${PYTHONPATH:-}"
export LD_LIBRARY_PATH="${LD_LIBRARY_PATH:-}"
export CMAKE_PREFIX_PATH="${CMAKE_PREFIX_PATH:-}"

export CC=${TRIQS_CC:-gcc}
export CXX=${TRIQS_CXX:-g++}
export FC=${TRIQS_FC:-gfortran}
export MPICC=${TRIQS_MPICC:-mpicc}
export MPICXX=${TRIQS_MPICXX:-mpicxx}
export CPM_SOURCE_CACHE=${TRIQS_CPM_SOURCE_CACHE:-"$ROOT/cpm.cache"}
export OMP_NUM_THREADS=${OMP_NUM_THREADS:-1}
export MKL_NUM_THREADS=${MKL_NUM_THREADS:-1}
export OPENBLAS_NUM_THREADS=${OPENBLAS_NUM_THREADS:-1}
export NUMEXPR_NUM_THREADS=${NUMEXPR_NUM_THREADS:-1}

PYTHON=${TRIQS_PYTHON:-"$ENV/bin/python"}
if [ ! -x "$PYTHON" ]; then
    echo "Python interpreter not found: $PYTHON" >&2
    exit 1
fi
if [ "${TRIQS_APPEND_ENV_LIB:-1}" = 1 ]; then
    export LD_LIBRARY_PATH="${LD_LIBRARY_PATH:+$LD_LIBRARY_PATH:}$ENV/lib"
fi

GMP_ROOT=${TRIQS_GMP_ROOT:-}
if [ -z "$GMP_ROOT" ] && [ -f "$ENV/include/gmp.h" ]; then
    GMP_ROOT="$ENV"
fi
export GMP_ROOT

CLANG_LIBRARY_FILE=${TRIQS_LIBCLANG:-}
if [ -z "$CLANG_LIBRARY_FILE" ]; then
    for candidate in "$ENV/lib/libclang.so" "$ENV/lib/libclang.so.13" "$ENV/lib/libclang.dylib"; do
        if [ -f "$candidate" ]; then
            CLANG_LIBRARY_FILE="$candidate"
            break
        fi
    done
fi
if [ -n "$CLANG_LIBRARY_FILE" ]; then
    export CLANG_LIBRARY_FILE
    export LIBCLANG_PATH=$(dirname "$CLANG_LIBRARY_FILE")
fi

mkdir -p "$BUILD_ROOT" "$PREFIX/build-info"
if command -v module >/dev/null 2>&1; then module list 2>&1 || true; fi
"$PYTHON" --version
"$CXX" --version | sed -n '1p'
"$FC" --version | sed -n '1p'
cmake --version | sed -n '1p'
if command -v make >/dev/null 2>&1; then make --version | sed -n '1p'; fi
if command -v ninja >/dev/null 2>&1; then ninja --version; fi

if ! "$PYTHON" -c 'import mpi4py' >/dev/null 2>&1; then
    shopt -s nullglob
    mpi4py_sdist=("$PKG"/mpi4py-*.tar.gz)
    if [ "${#mpi4py_sdist[@]}" -ne 1 ]; then
        echo 'Expected exactly one mpi4py source archive' >&2
        exit 1
    fi
    "$PYTHON" -m pip install --no-index --no-deps --no-build-isolation \
        --no-binary=mpi4py "${mpi4py_sdist[0]}"
fi
"$PYTHON" -c 'from mpi4py import MPI; print("mpi4py", MPI.get_vendor())'
if [ -n "$CLANG_LIBRARY_FILE" ]; then
    "$PYTHON" -c 'from clang import cindex; import os; cindex.Config.set_library_file(os.environ["CLANG_LIBRARY_FILE"]); cindex.Index.create(); print("clang Python binding: OK")'
fi

read -r -a mpiexec_cmd <<< "${TRIQS_MPIEXEC:-mpirun}"
"${mpiexec_cmd[@]}" "${TRIQS_MPIEXEC_NUMPROC_FLAG:--np}" 2 "$PYTHON" \
    -c 'from mpi4py import MPI; c=MPI.COMM_WORLD; assert c.allreduce(c.rank) == 1; print("MPI two-rank smoke test: OK")'

build_component() {
    local component=$1
    local source_dir="$SRC/$component"
    local build_dir="$BUILD_ROOT/$component"
    if [ ! -f "$source_dir/CMakeLists.txt" ]; then
        echo "Missing source tree: $source_dir" >&2
        return 1
    fi
    if [ "$component" != triqs ]; then
        # shellcheck disable=SC1091
        source "$PREFIX/share/triqs/triqsvars.sh"
    fi

    local -a cmake_args=(
        -DCMAKE_INSTALL_PREFIX="$PREFIX"
        -DCMAKE_BUILD_TYPE=Release
        -DCMAKE_C_COMPILER="$CC"
        -DCMAKE_CXX_COMPILER="$CXX"
        -DCMAKE_Fortran_COMPILER="$FC"
        -DPYTHON_EXECUTABLE="$PYTHON"
        -DPython_EXECUTABLE="$PYTHON"
        -DCPP2PY_PYTHON_EXECUTABLE="$PYTHON"
        -DBuild_Deps=Always
        -DBuild_Tests=ON
        -DFETCHCONTENT_SOURCE_DIR_C2PY="$SRC/c2py"
        -DFETCHCONTENT_FULLY_DISCONNECTED=ON
        -DHDF5_PREFER_PARALLEL=ON
    )
    if [ -n "${TRIQS_BOOST_ROOT:-}" ]; then
        cmake_args+=(
            -DBOOST_ROOT="$TRIQS_BOOST_ROOT"
            -DBoost_INCLUDE_DIR="$TRIQS_BOOST_ROOT/include"
        )
    fi
    if [ -n "$GMP_ROOT" ]; then cmake_args+=(-DGMP_ROOT="$GMP_ROOT"); fi
    if [ -n "$CLANG_LIBRARY_FILE" ]; then cmake_args+=(-DLIBCLANG_LOCATION="$CLANG_LIBRARY_FILE"); fi
    if [ -n "${TRIQS_BLAS_VENDOR:-}" ]; then cmake_args+=(-DBLA_VENDOR="$TRIQS_BLAS_VENDOR"); fi
    if [ -n "${TRIQS_CMAKE_ARGS:-}" ]; then
        local -a extra_args
        read -r -a extra_args <<< "$TRIQS_CMAKE_ARGS"
        cmake_args+=("${extra_args[@]}")
    fi

    cmake -S "$source_dir" -B "$build_dir" "${cmake_args[@]}"
    cmake --build "$build_dir" --parallel "$BUILD_JOBS"
    local -a ctest_cmd=(ctest --test-dir "$build_dir" --output-on-failure --parallel "$TEST_JOBS")
    if [ "$component" = maxent ] && [ "${TRIQS_ALLOW_MAXENT_SVD_TEST:-0}" = 1 ]; then
        echo "Excluding upstream machine-sensitive Py_maxent_result; keep this exception documented."
        ctest_cmd+=(--exclude-regex '^Py_maxent_result$')
    fi
    "${ctest_cmd[@]}"
    cmake --install "$build_dir"
}

if [ "$#" -eq 0 ]; then
    read -r -a components <<< "${TRIQS_COMPONENTS:-triqs cthyb ctseg hubbardI hartree_fock dftkit dft_tools maxent solid_dmft}"
    set -- "${components[@]}"
fi
for component in "$@"; do
    echo "===== BUILD $component ====="
    build_component "$component"
done

cp "$ROOT/versions.tsv" "$PREFIX/build-info/versions.tsv"
cp "$SCRIPT_DIR"/*.sh "$PREFIX/build-info/" 2>/dev/null || true
printf '\nInstalled selected components into %s\n' "$PREFIX"
