#!/bin/bash
# Prepare the same dependency modules for both comparison builds. The caller
# links Hangul.framework. A packaged Gureum.app usually omits its headers.
set -euo pipefail

if [[ $# -ne 1 || ${1:-} != /* || ${1:-} == / ]]; then
  echo "usage: bash tools/compare/deps.sh /absolute/build-directory" >&2
  exit 2
fi
mkdir -p "$1"
cd "$1"
mkdir -p headers/Hangul modules

# The cache can consist of only the listed sources (no .git required).
# Check each Git blob ID even when offline, and never overwrite a mismatched
# source. Fetch only missing dependencies and never run a package build script.
scratch=$(mktemp -d "$PWD/.compare-deps.XXXXXX")
trap 'rm -rf -- "$scratch"' EXIT
prepare_sources() {
  local dest=$1 repo=$2 revision=$3 path blob file fetched=no
  shift 3
  while (( $# )); do
    path=$1
    blob=$2
    shift 2
    file="$dest/$path"
    if [[ ! -f "$file" ]]; then
      if [[ ${GUREUM_COMPARE_OFFLINE:-0} == 1 ]]; then
        echo "Offline comparison is missing $PWD/$file" >&2
        exit 1
      fi
      if [[ $fetched == no ]]; then
        git init -q "$scratch/$dest"
        git -C "$scratch/$dest" fetch --quiet --depth=1 --no-tags \
          "https://github.com/$repo.git" "$revision"
        fetched=yes
      fi
      git -C "$scratch/$dest" checkout --quiet "$revision" -- "$path"
      mkdir -p "$(dirname "$file")"
      cp "$scratch/$dest/$path" "$file"
    fi
    if [[ $(git hash-object --no-filters -- "$file") != "$blob" ]]; then
      echo "Unexpected source $PWD/$file for $repo@$revision. Use a clean build directory." >&2
      exit 1
    fi
    if [[ -n ${GUREUM_EXPORT_SOURCES:-} ]]; then
      mkdir -p "$GUREUM_EXPORT_SOURCES/$(dirname "$file")"
      cp -X "$file" "$GUREUM_EXPORT_SOURCES/$file"
    fi
  done
}

# Fuse 1.4.0 and SwiftUp 0.1.3
prepare_sources fuse krisk/fuse-swift 26ba868691b2d8b7bf2b1322951eb591be70ccca \
  LICENSE 2dfb0b90205bd3c2c3bb38627241d487627d34ef \
  Fuse/Classes/Fuse.swift 9c0e0b22a39e3623a795c0e8639b9acc0c7cf46e \
  Fuse/Classes/FuseUtilities.swift ca13ca02650f847adcb9a59c065a4e30563775ef \
  Fuse/Classes/String+Fuse.swift 1ff79be1b8749d07cbaf158638fe13bd77b6f86e
prepare_sources swiftup youknowone/SwiftUp 9416d8dd501ba1dac94a3c1139fa3a7968233904 \
  LICENSE 811d01c6095d08966ee3084bda3f16ae016bccd8 \
  IOKit/SwiftIOKit/SwiftIOKit.swift a1de55552371b2c3d2338190da3a6fb0c4fb5ea9 \
  CoreServices/SwiftCoreServices/FSEvents.swift 08de6afa8c396e4d709f4ebae1af2cfcba56dc91

# Match the Objective-C submodule and its nested libhangul revision.
prepare_sources headers gureum/libhangul-objc b2ac799d7a049f69cc01c8eea5f425f2daac3fa5 \
  Hangul/Hangul-Umbrella.h 4ab99e812e01197c821dac242164ab75d2975cd8 \
  Hangul/HGCharacter.h 6706e98008e7081c6b9a0c6f4e2109d1a62c5895 \
  Hangul/HGHanja.h ea6d6b04915d2abd8c85863705074877617c852b \
  Hangul/HGInputContext.h e384fae24b2c871f98963cd646e799907cd306e4
prepare_sources libhangul gureum/libhangul 38ef8abe0140e3aa55d9f0be068bd9b3c03b0294 \
  COPYING 8add30ad590a65db7e5914f5417eac39a64402a3 \
  data/hanja/mssymbol.txt 31c4e63d74293b6a759d4a2005cd1e7333746631 \
  hangul/hangul-gettext.h 05606a2b8899d3bd6d99cf2eb0b12e3aa6ce2d96 \
  hangul/hangulctype.c 3e60a4deca23465a5c91c358667d30c2d4045188 \
  hangul/hangulinputcontext.c b17c14558ec591290cf39841ae572a049b308183 \
  hangul/hangulinternals.h 5b6c4bdf8d52eb47dd24c627f5e924f62d15611e \
  hangul/hangulkeyboard.c 3627c3dbbad90eba6dedbe8e6ecc123a8fb5b88b \
  hangul/hangulkeyboard.h 1d3953c43ca448b8186f8e627af7b3f8948567d0 \
  hangul/hanja.c abc2e0976514cc16e84aef7ff3f8845958bc910d \
  hangul/hanjacompatible.h 9156b82d5a2d8898fb059d85fe8e79991ab68e49 \
  hangul/hangul.h 6a58fcb3318ed7a07e6057f21c08985f264d22d1
prepare_sources objc gureum/libhangul-objc b2ac799d7a049f69cc01c8eea5f425f2daac3fa5 \
  COPYING 8add30ad590a65db7e5914f5417eac39a64402a3 \
  Hangul/HGCharacter.h 6706e98008e7081c6b9a0c6f4e2109d1a62c5895 \
  Hangul/HGCharacter.m 8bd22b1f661134f1284b1095895bf271a308386e \
  Hangul/HGHanja.h ea6d6b04915d2abd8c85863705074877617c852b \
  Hangul/HGHanja.m 78f9c17e430883e13a457b8df5fe85df474ca23c \
  Hangul/HGInputContext.h e384fae24b2c871f98963cd646e799907cd306e4 \
  Hangul/HGInputContext.m abd6e9b81b97d3f1d1805809e71af75e1a624229 \
  Hangul/Hangul-Umbrella.h 4ab99e812e01197c821dac242164ab75d2975cd8
cp libhangul/hangul/hangul.h headers/Hangul/hangul.h
printf '%s\n' 'module Hangul { header "Hangul/Hangul-Umbrella.h" export * }' > headers/module.modulemap

build_dependency() {
  local name=$1
  shift
  xcrun swiftc -target "$(uname -m)-apple-macosx${MACOSX_DEPLOYMENT_TARGET:-14.0}" -swift-version 5 -module-cache-path "$PWD/modules/cache" \
    -parse-as-library -emit-module -emit-library -static -module-name "$name" \
    -emit-module-path "$PWD/modules/$name.swiftmodule" -o "$PWD/modules/lib$name.a" "$@"
}
build_dependency Fuse fuse/Fuse/Classes/{Fuse,FuseUtilities,String+Fuse}.swift
build_dependency SwiftIOKit swiftup/IOKit/SwiftIOKit/SwiftIOKit.swift
build_dependency SwiftCoreServices swiftup/CoreServices/SwiftCoreServices/FSEvents.swift
