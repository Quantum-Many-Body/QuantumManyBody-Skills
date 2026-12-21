#!/bin/bash
#SBATCH --job-name=triqs-verify
#SBATCH --nodes=1
#SBATCH --ntasks=2
#SBATCH --cpus-per-task=1
#SBATCH --mem=8G
#SBATCH --time=00:30:00
#SBATCH --output=triqs-verify-%j.out
#SBATCH --error=triqs-verify-%j.err

set -euo pipefail
SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
VERSION=${TRIQS_VERSION:-4.0.2}
PREFIX=${TRIQS_PREFIX:-"$HOME/.local/triqs/$VERSION"}
ENV=${TRIQS_CONDA_ENV:-"$HOME/.conda/envs/triqs-$VERSION"}

if [ -n "${TRIQS_MODULES:-}" ]; then
    for module_name in $TRIQS_MODULES; do module load "$module_name"; done
fi

export PYTHONPATH="${PYTHONPATH:-}"
export LD_LIBRARY_PATH="${LD_LIBRARY_PATH:-}"
export CMAKE_PREFIX_PATH="${CMAKE_PREFIX_PATH:-}"
# shellcheck disable=SC1091
source "$PREFIX/share/triqs/triqsvars.sh"
if [ "${TRIQS_APPEND_ENV_LIB:-1}" = 1 ]; then
    export LD_LIBRARY_PATH="${LD_LIBRARY_PATH:+$LD_LIBRARY_PATH:}$ENV/lib"
fi

export OMP_NUM_THREADS=${OMP_NUM_THREADS:-1}
export MKL_NUM_THREADS=${MKL_NUM_THREADS:-1}
export OPENBLAS_NUM_THREADS=${OPENBLAS_NUM_THREADS:-1}
export NUMEXPR_NUM_THREADS=${NUMEXPR_NUM_THREADS:-1}
PYTHON=${TRIQS_PYTHON:-"$ENV/bin/python"}

"$PYTHON" "$SCRIPT_DIR/verify_triqs.py" "$PREFIX/verification/serial"
read -r -a mpiexec_cmd <<< "${TRIQS_MPIEXEC:-mpirun}"
"${mpiexec_cmd[@]}" "${TRIQS_MPIEXEC_NUMPROC_FLAG:--np}" 2 \
    "$PYTHON" "$SCRIPT_DIR/verify_triqs.py" "$PREFIX/verification/mpi2"

mkdir -p "$PREFIX/verification"
: > "$PREFIX/verification/ldd.txt"
for library in "$PREFIX"/lib*/libtriqs.so \
    "$PREFIX"/lib/python*/site-packages/triqs_cthyb/solver_core*.so \
    "$PREFIX"/lib/python*/site-packages/triqs/mesh/meshes*.so; do
    if [ -f "$library" ]; then
        echo "Checking $library" >> "$PREFIX/verification/ldd.txt"
        ldd "$library" >> "$PREFIX/verification/ldd.txt" 2>&1
    fi
done
if ! grep -q '^Checking ' "$PREFIX/verification/ldd.txt" || \
    grep -E 'not found' "$PREFIX/verification/ldd.txt"; then
    echo 'Runtime dependency check failed; see verification/ldd.txt' >&2
    exit 1
fi
for root in "${TRIQS_BUILD_ROOT:-}" "${TRIQS_WORK_ROOT:-}"; do
    if [ -n "$root" ] && grep -F -- "$root" "$PREFIX/verification/ldd.txt"; then
        echo "Runtime dependency points into a temporary/source directory: $root" >&2
        exit 1
    fi
done
