# The automation entry point. CI calls `make check`; so does a contributor.
#
# Nothing here installs anything. The toolchain arrives from `guix shell -D -f guix.scm`,
# which is the same set on a contributor's machine and inside the CI executor image.

SHELL := bash

.PHONY: check pairing invariants site clean test docs

# Everything a change must satisfy before it can land.
check: docs test
docs: pairing
test: invariants

# Every bilingual pair was edited together.
pairing:
	python3 scripts/verify-pairing.py

# The six invariants of the composition contract, against src/eutopia/cordis.scm.
#
# This fails while the implementation is absent, and that is the state the project is in:
# the contract is settled and the code is not written. A job that skipped instead would
# report a passing build for a project with no implementation.
invariants:
	@if [ ! -f src/eutopia/cordis.scm ]; then \
	  echo "no implementation at src/eutopia/cordis.scm"; \
	  echo "the contract suite cannot run"; \
	  exit 1; \
	fi
	guile -L src test/invariants.scm

# The site builds in strict mode, so a link that resolves nowhere fails here.
site:
	mkdocs build --clean --strict

clean:
	rm -rf site
