#!/usr/bin/env bash

# --- Functions ---

function build_install_stage() {
  # Builds SBCL under a custom stage_dir by copying the source files from src_dir (keeps original src)
  # Installs SBCL under install_dir
  local src_dir=$1
  local stage_dir=$2
  local install_dir=$3

  # Remember the current directory
  local current_dir
  current_dir=$(pwd)

  # Prepare the stage/build directory
  mkdir -p "${stage_dir}"
  cp -r "${src_dir}"/* "${stage_dir}"

  # Configure SBCL build arguments, like host architecture, enable fancy features
  if [[ "${target_platform}" == "linux-ppc64le" ]]; then
    SBCL_ARGS+=(--arch=ppc64)
    export SBCL_MAKE_TARGET_2_OPTIONS="--dynamic-space-size 1024"
    export SBCL_RUNTIME_LAUNCHER="${BUILD_PREFIX}/bin/qemu-execve-ppc64le"
  elif [[ "${target_platform}" == "linux-riscv64" ]]; then
    export CC="${ZIG_CC}"
    SBCL_ARGS+=(--arch=riscv64 --without-sb-core-compression)
    export SBCL_MAKE_TARGET_2_OPTIONS="--dynamic-space-size 1024"
    export SBCL_RUNTIME_LAUNCHER="${BUILD_PREFIX}/bin/qemu-execve-riscv64"
    export SBCL_CONTRIB_LAUNCHER="${BUILD_PREFIX}/bin/qemu-riscv64"
  elif [[ "${target_platform}" == "win-64" ]]; then
    export CC="x86_64-w64-mingw32-gcc"
    SBCL_ARGS=(--fancy)
  elif [[ "${target_platform}" == "win-arm64" ]]; then
    # Config.arm64-win32 is patched (0005) to set CC = clang only when CC has make's default origin, so CC from the environment wins.
    if [[ -z "${ZIG_CC:-}" && -f "${BUILD_PREFIX}/Library/bin/aarch64-w64-mingw32-zig-cc.exe" ]]; then
      export ZIG_CC="${BUILD_PREFIX}/Library/bin/aarch64-w64-mingw32-zig-cc.exe"
    fi
    if [[ -z "${ZIG_CC:-}" ]]; then
      echo "ERROR: ZIG_CC is not defined; zig_win-arm64 activation is required"
      exit 1
    fi
    export CC="${ZIG_CC//\\//}"
    echo "Using CC=${CC}"
    # --arch is mandatory: make-config.sh guesses from uname -m, which reports x86_64 under emulated msys
    # The conda sbcl defaults to a 1 GiB heap, which the xc-host stage exhausts
    SBCL_ARGS=(--fancy --arch=arm64 "--xc-host=sbcl --dynamic-space-size 4096 --disable-debugger --no-userinit --no-sysinit")
  else
    # The bootstrap sbcl defaults to a 1 GiB heap, which the xc-host stage exhausts on osx-arm64
    SBCL_ARGS=(--fancy "--xc-host=sbcl --dynamic-space-size 4096 --disable-debugger --no-userinit --no-sysinit")
  fi
  
  # Build and install SBCL
  cd "${stage_dir}"
    if [[ "${target_platform}" == win-* ]]; then
      # The dll target needs to be added to the GNUmakefile. This cannot be done by patching
      # the source due to the tabulation needed by Makefile syntax (recipe line starts with a TAB).
      cat >> src/runtime/GNUmakefile <<'EOF'
libsbcl.dll: $(PIC_OBJS)
	$(CC) -shared -o $@ $(filter %.o,$^) $(LIBS) $(SOFLAGS) -Wl,--export-all-symbols -Wl,--out-implib,libsbcl.lib
EOF
    else
      # zig-cc (clang) does not pick up conda's include path the way gcc did; make zstd.h findable
      export CPPFLAGS="${CPPFLAGS:-} -I${PREFIX}/include"
    fi

    bash -x make.sh "${SBCL_ARGS[@]}" 2>&1 | tee "${SRC_DIR}/sbcl-make.log"
    rc=${PIPESTATUS[0]}
    if [ $rc -ne 0 ]; then
        echo "=== make.sh FAILED with rc=$rc, dumping SBCL internal logs ==="
        for f in output/build*.log output/*.log _conda-build/output/*.log build-output.log; do
            if [ -f "$f" ]; then
                echo "--- $f ---"
                tail -300 "$f"
            fi
        done
        exit $rc
    fi

    INSTALL_ROOT=${install_dir}
    SBCL_HOME=${INSTALL_ROOT}/lib/sbcl
    install_bin=${INSTALL_ROOT}/bin
    if [[ ${target_platform} == win-* ]]; then
        install_bin=$(cygpath -u "${INSTALL_ROOT}")/bin
    fi
    export INSTALL_ROOT SBCL_HOME PATH=${install_bin}:${PATH}
    bash install.sh

    # Build shared library on linux systems
    bash make-shared-library.sh > _sbcl_lib_build.log 2>&1
    if [[ "${target_platform}" == win-* ]]; then
      mkdir -p "${install_dir}/bin" "${install_dir}/lib"
      cp src/runtime/libsbcl.dll "${install_dir}/bin/libsbcl.dll"
      cp src/runtime/libsbcl.lib "${install_dir}/lib/libsbcl.lib"
    else
      install -m 644 src/runtime/libsbcl.so "${install_dir}/lib/libsbcl.so"
    fi

    if [[ $(uname) == Darwin ]]; then
      ln -s "${install_dir}/lib/libsbcl.so" "${install_dir}/lib/libsbcl.dylib"
    fi

    if [[ "${target_platform}" != win-* && "${CONDA_BUILD_CROSS_COMPILATION:-0}" == "0" ]]; then
      strip "${install_dir}"/bin/sbcl
    fi
  cd "${current_dir}"
}

# --- Main ---

set -ex

if [[ "${target_platform}" == win-* ]]; then
  # rattler-build may pass backslash paths; make.sh platform detection needs MSYSTEM
  export PREFIX="${PREFIX//\\//}" BUILD_PREFIX="${BUILD_PREFIX//\\//}"
  export SRC_DIR="${SRC_DIR//\\//}" RECIPE_DIR="${RECIPE_DIR//\\//}"
  [[ -n "${CONDA_PREFIX:-}" ]] && export CONDA_PREFIX="${CONDA_PREFIX//\\//}"
  [[ -n "${ZIG_CC:-}" ]] && export ZIG_CC="${ZIG_CC//\\//}"
  export MSYSTEM="${MSYSTEM:-UCRT64}"
fi

build_install_stage "${SRC_DIR}/sbcl-source" "${SRC_DIR}/_conda-build" "${PREFIX}"

# Copy the license and credits for conda-recipe packaging
cp "${SRC_DIR}"/sbcl-source/COPYING "${SRC_DIR}"
cp "${SRC_DIR}"/sbcl-source/CREDITS "${SRC_DIR}"

# Copy the [de]activate scripts to $PREFIX/etc/conda/[de]activate.d.
# This will allow them to be run on environment activation.
if [[ "${target_platform}" == win-* ]]; then
  ACTIVATE_EXT=bat
else
  ACTIVATE_EXT=sh
fi
for CHANGE in "activate" "deactivate"
do
  mkdir -p "${PREFIX}/etc/conda/${CHANGE}.d"
  cp "${RECIPE_DIR}/scripts/${CHANGE}.${ACTIVATE_EXT}" "${PREFIX}/etc/conda/${CHANGE}.d/${PKG_NAME}-${CHANGE}.${ACTIVATE_EXT}"
done

# Provide sbclrc that loads files from sbclrc.d directory
install -Dm644 "${RECIPE_DIR}/sbclrc" "${PREFIX}/lib/sbcl/sbclrc"
mkdir -p "${PREFIX}/lib/sbcl/sbclrc.d"
install -m644 "${RECIPE_DIR}/sbclrc.d/00-README.lisp" "${PREFIX}/lib/sbcl/sbclrc.d/"
