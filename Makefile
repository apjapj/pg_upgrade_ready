EXTENSION = pg_upgrade_ready
DATA      = pg_upgrade_ready--0.1.0.sql pg_upgrade_ready--0.1.0--0.2.0.sql pg_upgrade_ready--0.2.0.sql pg_upgrade_ready--0.2.0--0.3.0.sql pg_upgrade_ready--0.3.0.sql
PGFILEDESC = "pg_upgrade_ready - a catalog pre-check before a PostgreSQL major upgrade"

PG_CONFIG = pg_config
PGXS := $(shell $(PG_CONFIG) --pgxs)
include $(PGXS)

TESTDB ?= postgres

prove:
	pg_prove --dbname $(TESTDB) test/*.sql

lint:
	./scripts/lint.sh

check-contract:
	./scripts/check-contract.sh

check-floor:
	./scripts/check-floor.sh

bench-overhead:
	./scripts/bench-overhead.sh $(if $(REPEAT),--repeat=$(REPEAT),)

check-upgrade:
	./scripts/check-upgrade.sh

check-uninstall:
	./scripts/check-uninstall.sh

.PHONY: prove lint check-contract check-floor bench-overhead check-upgrade check-uninstall
