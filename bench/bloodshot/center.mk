# Optional image validation: make -C bench/bloodshot -f center.mk center
include Makefile
.PHONY: center
center: $(BUILD)/center

$(BUILD)/center: $(filter-out $(BUILD)/trace/integrate.o,$(OBJECTS)) $(BUILD)/center.o
	$(CLANG) $(LDFLAGS) $^ $(LDLIBS) -o $@

$(BUILD)/center.o: center.c
	@mkdir -p $(@D)
	$(CLANG) $(CPPFLAGS) $(CFLAGS) -MMD -MP -c $< -o $@

-include $(BUILD)/center.d
