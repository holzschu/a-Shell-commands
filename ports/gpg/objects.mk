wasm.a: $(gpg_agent_OBJECTS) $(gpg_OBJECTS)
	$(AR) rcs $@ $^

generated: $(BUILT_SOURCES)
