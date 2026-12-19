#!/usr/bin/env bash
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
vendor="$root/Vendor/texpresso"
provider="${1:-}"
if [[ -z "$provider" ]]; then
  if command -v kpsewhich >/dev/null; then provider=texlive; else provider=tectonic; fi
fi
if [[ "$provider" != texlive && "$provider" != tectonic ]]; then
  echo "Usage: bash Scripts/test-live-parity.sh [texlive|tectonic]" >&2
  exit 2
fi
if [[ ! -x "$vendor/build/texpresso-xetex" ]]; then
  echo "Build TeXpresso with Scripts/build-texpresso.sh first." >&2
  exit 2
fi

mkdir -p "$root/.build"
scratch="$(mktemp -d "$root/.build/live-parity.XXXXXX")"
trap 'rm -rf "$scratch"' EXIT
cat > "$scratch/Makefile" <<'MAKE'
.PHONY: instantex-parity
instantex-parity: $(filter-out $(DIR)/engine_tex.o,$(DIR_OBJECTS)) $(DIR)/libmydvi.a $(BUILD)/common/libcommon.a
	$(CC) -c -o "$(INSTANTEX_TEST_DIR)/parity.o" -I. -I../dvi -I../include "$(INSTANTEX_ROOT)/Scripts/live-parity.c"
	$(LDCC) -o "$(INSTANTEX_TEST_DIR)/parity" "$(INSTANTEX_TEST_DIR)/parity.o" $^ $(LIBS)
MAKE

make -s -C "$vendor/src/frontend" -f Makefile -f "$scratch/Makefile" instantex-parity \
  INSTANTEX_ROOT="$root" INSTANTEX_TEST_DIR="$scratch"

cd "$scratch"
if XDG_CACHE_HOME="$root/.build/live-parity-cache" ./parity "$vendor/build/texpresso-xetex" "$provider" >editor.log 2>engine.log; then
  sed -n '/^Edit /p; /^Parity passed/p' engine.log
else
  tail -80 engine.log >&2
  exit 1
fi
