# Usage: make demo, make test or make clean. No network targets except deps.
RS = Rscript --vanilla
INCLUDE = $(shell $(RS) -e 'cat(R.home("include"))')
SHARED = -shared
ifeq ($(shell uname),Darwin)
SHARED = -bundle -undefined dynamic_lookup
endif

.PHONY: demo test clean deps
demo: guard.so
	$(RS) triage.R

test: guard.so
	$(RS) tests/run.R

deps:
	$(RS) install.R

guard.so: guard.c
	$(CC) -std=c11 -O2 -Wall -Wextra -Werror -fPIC $(SHARED) -I"$(INCLUDE)" $< -o $@

clean:
	$(RM) guard.so
