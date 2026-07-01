# boro/pgautoupgrade build helpers
#
# make build   - local single-arch build (loads into local docker)
# make push    - multi-arch build + push to Docker Hub (needs buildx + login)
# make test    - build, then assert the vector extension is present
#
# Override PG_MAJOR to pick the target major, e.g. `make build PG_MAJOR=16`.

IMAGE        ?= boro/pgautoupgrade
PG_MAJOR     ?= 17
VARIANT      ?= trixie
PGVECTOR_REF ?= v0.8.3
PLATFORMS    ?= linux/amd64,linux/arm64

# Base pgautoupgrade image to build FROM (<major>-<variant>).
PGAUTO_TAG   := $(PG_MAJOR)-$(VARIANT)

# Published tag is the bare Postgres major (:17).
TAG_MAIN     := $(IMAGE):$(PG_MAJOR)

BUILD_ARGS := --build-arg PGAUTO_TAG=$(PGAUTO_TAG) --build-arg PGVECTOR_REF=$(PGVECTOR_REF)

.PHONY: build push test print-tags

build:
	docker build $(BUILD_ARGS) -t $(TAG_MAIN) .

push:
	docker buildx build $(BUILD_ARGS) \
		--platform $(PLATFORMS) \
		-t $(TAG_MAIN) \
		--push .

test: build
	docker run --rm --entrypoint sh $(TAG_MAIN) -c \
		'test -f "$$(pg_config --sharedir)/extension/vector.control" && echo "pgvector OK"'

print-tags:
	@echo $(TAG_MAIN)
