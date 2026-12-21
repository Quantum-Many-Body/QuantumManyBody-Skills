#!/bin/bash
#SBATCH --job-name=triqs-build
#SBATCH --nodes=1
#SBATCH --ntasks=1
#SBATCH --cpus-per-task=8
#SBATCH --mem=32G
#SBATCH --time=04:00:00
#SBATCH --output=triqs-build-%j.out
#SBATCH --error=triqs-build-%j.err

set -euo pipefail
SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
export TRIQS_BUILD_JOBS=${TRIQS_BUILD_JOBS:-${SLURM_CPUS_PER_TASK:-8}}
export TRIQS_TEST_JOBS=${TRIQS_TEST_JOBS:-2}
# Set to 0 to include the upstream machine-sensitive random-SVD MaxEnt test.
export TRIQS_ALLOW_MAXENT_SVD_TEST=${TRIQS_ALLOW_MAXENT_SVD_TEST:-1}
bash "$SCRIPT_DIR/build_triqs.sh" "$@"
