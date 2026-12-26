# The Crypto framework (MIT; see LICENSE).
#
#   make            libCrypto for the host, in build/
#   make test       the vector tests and a program linked against libCrypto
#   make ct         the timing-independence tests (best on a quiet machine)
#   make clean
#
# XCC picks the compiler (default: xcc on PATH). A=<target> cross-builds the
# library, as xcc -A does; set EXT to its suffix (.so, .dylib, .dll). Small
# targets without libraries (xt6502, m68k) take the sources instead:
# #import "Crypto.xc" with -I src -I lib.

XCC   ?= xcc
A     ?=
ARCH   = $(if $(A),-A $(A),)
BUILD  = build$(if $(A),/$(A),)
EXT   ?= $(if $(filter Darwin,$(shell uname -s)),.dylib,.so)

SRCS = Crypto.xc $(wildcard src/*.xc) $(wildcard lib/*.xc)

all: lib

lib: $(BUILD)/libCrypto$(EXT)

$(BUILD)/libCrypto$(EXT): $(SRCS)
	@mkdir -p $(BUILD)
	$(XCC) $(ARCH) --emit-lib -I src -I lib -o $@ Crypto.xc

test:
	XCC="$(XCC)" ./tests/run.sh

ct:
	XCC="$(XCC)" ./tests/run.sh ct

clean:
	rm -rf build

.PHONY: all lib test ct clean
