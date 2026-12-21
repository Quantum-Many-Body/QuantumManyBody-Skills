#!/bin/bash
# Prepare a TRIQS source environment. This script does not compile or run calculations.
set -euo pipefail

VERSION=${TRIQS_VERSION:-4.0.2}
ROOT=${TRIQS_WORK_ROOT:-"$HOME/.triqs/stack/$VERSION"}
SRC="$ROOT/sources"
ARCH="$ROOT/archives"
PKG="$ROOT/packages"
ENV=${TRIQS_CONDA_ENV:-"$HOME/.conda/envs/triqs-$VERSION"}
CONDA=${TRIQS_CONDA:-conda}
CONDA_CHANNEL=${TRIQS_CONDA_CHANNEL:-https://conda.anaconda.org/conda-forge}
PIP_INDEX=${TRIQS_PIP_INDEX:-https://pypi.org/simple}
CODELOAD_BASE=${TRIQS_CODELOAD_BASE:-https://codeload.github.com}

if ! command -v "$CONDA" >/dev/null 2>&1 && [ ! -x "$CONDA" ]; then
    echo "Conda executable not found: $CONDA. Set TRIQS_CONDA or install a user-level Conda." >&2
    exit 1
fi

mkdir -p "$SRC" "$ARCH" "$PKG" "$HOME/.conda/pkgs" "$HOME/.cache/pip"
export CONDA_PKGS_DIRS=${CONDA_PKGS_DIRS:-"$HOME/.conda/pkgs"}
export PIP_CACHE_DIR=${PIP_CACHE_DIR:-"$HOME/.cache/pip"}

if [ ! -x "$ENV/bin/python" ]; then
    "$CONDA" create --yes --prefix "$ENV" \
        --override-channels --channel "$CONDA_CHANNEL" \
        python=3.12 pip numpy scipy matplotlib mako sympy \
        scikit-image numpydoc decorator tomli cython gmp
else
    if ! "$ENV/bin/python" -c 'import Cython' >/dev/null 2>&1; then
        "$CONDA" install --yes --prefix "$ENV" \
            --override-channels --channel "$CONDA_CHANNEL" cython
    fi
    if [ ! -f "$ENV/include/gmp.h" ] || [ ! -e "$ENV/lib/libgmpxx.so" ]; then
        "$CONDA" install --yes --prefix "$ENV" \
            --override-channels --channel "$CONDA_CHANNEL" gmp
    fi
fi

"$ENV/bin/python" -m pip install --index-url "$PIP_INDEX" --no-cache-dir clang
if ! compgen -G "$PKG/mpi4py-*.tar.gz" >/dev/null; then
    "$ENV/bin/python" -m pip download --index-url "$PIP_INDEX" \
        --no-cache-dir --no-deps --no-build-isolation --no-binary=mpi4py \
        --dest "$PKG" mpi4py
fi

fetch_repo() {
    local name=$1
    local repo=$2
    local ref=$3
    local kind=${4:-tags}
    local archive="$ARCH/$name-$ref.tar.gz"
    local dest="$SRC/$name"
    local url="$CODELOAD_BASE/$repo/tar.gz/refs/$kind/$ref"

    if [ ! -f "$archive" ]; then
        curl -fL --retry 3 --connect-timeout 15 --max-time 300 \
            "$url" -o "$archive.tmp"
        if ! tar -tzf "$archive.tmp" >/dev/null 2>&1; then
            rm -f "$archive.tmp"
            echo "Downloaded archive is not a valid gzip tar file: $url" >&2
            return 1
        fi
        mv "$archive.tmp" "$archive"
    fi
    tar -tzf "$archive" >/dev/null

    if [ -f "$dest/.triqs-source-complete" ]; then
        echo "Using existing $name source at $dest"
        return
    elif [ -e "$dest" ]; then
        echo "Refusing to overwrite incomplete source directory: $dest" >&2
        return 1
    fi

    local top
    top=$(tar -tzf "$archive" | sed -n '1s|/.*||p')
    if [ -z "$top" ]; then
        echo "Cannot determine archive root for $archive" >&2
        return 1
    fi
    tar -xzf "$archive" -C "$SRC"
    mv "$SRC/$top" "$dest"
    printf 'repo=%s\nref=%s\nkind=%s\n' "$repo" "$ref" "$kind" > "$dest/.triqs-source-complete"
}

fetch_repo triqs TRIQS/triqs 4.0.2
fetch_repo cthyb TRIQS/cthyb 4.0.1
fetch_repo ctseg TRIQS/ctseg 4.0.1
fetch_repo hubbardI TRIQS/hubbardI 4.0.0
fetch_repo hartree_fock TRIQS/hartree_fock 4.0.0
fetch_repo dftkit TRIQS/dftkit 4.0.1
fetch_repo dft_tools TRIQS/dft_tools 4.0.0
fetch_repo maxent TRIQS/maxent 4.0.1
fetch_repo solid_dmft TRIQS/solid_dmft 4.0.0

fetch_repo Cpp2Py TRIQS/cpp2py main heads
fetch_repo itertools TRIQS/itertools 2.0.0
fetch_repo mpi TRIQS/mpi 2.0.0
fetch_repo h5 TRIQS/h5 2.0.1
fetch_repo nda TRIQS/nda 2.0.0
fetch_repo cppdlr flatironinstitute/cppdlr 1.3.0
fetch_repo fmt fmtlib/fmt 12.2.0
fetch_repo GTest google/googletest v1.17.0
fetch_repo cpm cpm-cmake/CPM.cmake v0.42.0
fetch_repo c2py flatironinstitute/c2py 0.9.x heads
fetch_repo spdlog gabime/spdlog v1.15.1
mkdir -p "$ROOT/cpm.cache/cpm"
cp "$SRC/cpm/cmake/CPM.cmake" "$ROOT/cpm.cache/cpm/CPM_0.42.0.cmake"

link_dep() {
    local app=$1
    local dep=$2
    local dep_dir="$SRC/$app/deps"
    local dst="$dep_dir/$dep"
    mkdir -p "$dep_dir"
    if [ -L "$dst" ]; then
        if [ "$(readlink "$dst")" != "../../$dep" ]; then
            echo "Unexpected existing dependency link: $dst -> $(readlink "$dst")" >&2
            return 1
        fi
    elif [ -e "$dst" ]; then
        echo "Refusing to replace existing dependency: $dst" >&2
        return 1
    else
        ln -s "../../$dep" "$dst"
    fi
}

for app in triqs cthyb ctseg hubbardI hartree_fock dftkit dft_tools maxent solid_dmft; do
    for dep in Cpp2Py itertools mpi h5 nda cppdlr fmt GTest c2py spdlog; do
        link_dep "$app" "$dep"
    done
done

sha256_file() {
    if command -v sha256sum >/dev/null 2>&1; then
        sha256sum "$1" | awk '{print $1}'
    elif command -v shasum >/dev/null 2>&1; then
        shasum -a 256 "$1" | awk '{print $1}'
    else
        echo 'Need sha256sum or shasum to record source hashes.' >&2
        return 1
    fi
}

{
    printf 'name\trepo\tref\tarchive_sha256\n'
    for repo in triqs cthyb ctseg hubbardI hartree_fock dftkit dft_tools maxent solid_dmft Cpp2Py itertools mpi h5 nda cppdlr fmt GTest cpm c2py spdlog; do
        ref=$(sed -n 's/^ref=//p' "$SRC/$repo/.triqs-source-complete")
        printf '%s\t%s\t%s\t%s\n' "$repo" "$(sed -n 's/^repo=//p' "$SRC/$repo/.triqs-source-complete")" \
            "$ref" "$(sha256_file "$ARCH/$repo-$ref.tar.gz")"
    done
} > "$ROOT/versions.tsv"
"$CONDA" list --prefix "$ENV" --explicit > "$ROOT/conda-explicit.txt"
"$ENV/bin/python" -m pip list --format=freeze > "$ROOT/python-packages.txt"

printf '\nPrepared environment: %s\nSources: %s\nmpi4py source: %s\n' "$ENV" "$SRC" "$PKG"
cat "$ROOT/versions.tsv"
