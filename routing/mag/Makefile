PROJECT_NAME ?= analog
MAGIC_RC := .magicrc

.PHONY: gds

../gds/$(PROJECT_NAME).gds:
	mkdir -p ../gds ../lef
	magic -rcfile $(MAGIC_RC) -noconsole -dnull tcl/update_gds_lef.tcl $(PROJECT_NAME)
	python tcl/fix_routing_lef.py ../gds/analog.gds ../lef/analog.lef

gds:  ../gds/$(PROJECT_NAME).gds

