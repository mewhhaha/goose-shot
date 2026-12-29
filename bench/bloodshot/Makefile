# Linux x86-64, as in Bloodshot docs/setup.md. Reuse an existing checkout.
# Invoke with make -C bench/bloodshot BLOODSHOT=/path/to/bloodshot -j4
BLOODSHOT ?= ../../../bloodshot
WGPU_HOME ?= $(HOME)/.local/opt/wgpu-29
BUILD ?= ../../build/bloodshot
CLANG ?= clang
CC ?= cc
HOST := $(BLOODSHOT)/src/linux
TRACE := $(HOST)/trace
CFLAGS += -std=c23 -O3 -march=native -Wall -Wextra
CPPFLAGS += -I$(TRACE) -I$(WGPU_HOME)/include
LDFLAGS += -L$(WGPU_HOME)/lib -Wl,-rpath,$(WGPU_HOME)/lib
LDLIBS += -lwgpu_native -lswscale -lavcodec -lavutil -lpng -lz -lm -pthread -ldl
SOURCES := $(HOST)/rows.c $(HOST)/compute.c $(HOST)/exr.c $(HOST)/exr_decode.c \
  $(wildcard $(TRACE)/*.c $(TRACE)/fire/*.c $(TRACE)/gpu/*.c)
OBJECTS := $(patsubst $(HOST)/%.c,$(BUILD)/%.o,$(SOURCES))
.PHONY: all fixture
all: fixture $(BUILD)/reference
fixture: $(BUILD)/pottery.mesh

$(BUILD)/pottery.mesh: $(BUILD)/fixture
	$< $@

$(BUILD)/fixture: fixture.c
	@mkdir -p $(@D)
	$(CC) -std=c11 -O2 -Wall -Wextra $< -lm -o $@

$(BUILD)/reference: $(OBJECTS) $(BUILD)/reference.o
	$(CLANG) $(LDFLAGS) $^ $(LDLIBS) -o $@

$(BUILD)/reference.o: reference.c
	@mkdir -p $(@D)
	$(CLANG) $(CPPFLAGS) $(CFLAGS) -MMD -MP -c $< -o $@

$(BUILD)/%.o: $(HOST)/%.c
	@mkdir -p $(@D)
	$(CLANG) $(CPPFLAGS) $(CFLAGS) -MMD -MP -c $< -o $@

-include $(OBJECTS:.o=.d) $(BUILD)/reference.d
