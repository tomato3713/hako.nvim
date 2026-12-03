.PHONY: test lint
test:
	nvim --headless --noplugin -u tests/minimal_init.lua -c "lua MiniTest.run()"
lint:
	luacheck .
