# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Jelius Basumatary <personal@jelius.dev>

RUSTC        ?= rustc
OUT_DIR      ?= $(CURDIR)/build/rust
BUNDLER_LIB  ?= $(OUT_DIR)/libweb_bundler.a
BUILD_RS_BIN := $(OUT_DIR)/web_build_rs

# Sources: auto-discovered, adding a file needs no Makefile edit
TS_SOURCES        := $(filter-out %.d.ts,$(wildcard *.ts))
PAGE_SOURCES      := $(wildcard pages/*.tsx)
COMPONENT_SOURCES := $(wildcard components/*.tsx)
TSX_SOURCES       := main.tsx $(PAGE_SOURCES) $(COMPONENT_SOURCES)
STYLE_SOURCES     := $(wildcard styles/*.css)
ALL_SOURCES       := $(TS_SOURCES) $(TSX_SOURCES)

# Outputs (babel: foo.ts -> build/foo.js, pages/x.tsx -> build/pages/x.js)
JS_OUTPUTS        := $(patsubst %.ts,build/%.js,$(TS_SOURCES)) \
                     $(patsubst %.tsx,build/%.js,$(TSX_SOURCES))
PAGE_OUTPUTS      := $(patsubst %.tsx,build/%.js,$(PAGE_SOURCES))
COMPONENT_OUTPUTS := $(patsubst %.tsx,build/%.js,$(COMPONENT_SOURCES))
WEB_ASSETS        := dist/index.html dist/main.js dist/styles.css

# Plain TS only needs type stripping; TSX also goes through the Solid transform.
BABEL     := npx babel --presets @babel/preset-typescript
BABEL_TSX := $(BABEL) --plugins @solidjs/babel-plugin

.DELETE_ON_ERROR:
.PHONY: all assets bundler pages components lint clean

all: bundler

assets: build/.lint.stamp $(WEB_ASSETS)

bundler: $(BUNDLER_LIB)

pages: $(PAGE_OUTPUTS)

components: $(COMPONENT_OUTPUTS)

build dist $(OUT_DIR):
	mkdir -p $@

build/.lint.stamp: $(ALL_SOURCES) $(wildcard tsconfig.json) | build
	npx tsc --noEmit
	touch $@

# NOTE: each pattern rule has exactly ONE prerequisite so `$<` is always the
# file being compiled. Never list other prerequisites before the source:
# `$<` is the FIRST prerequisite, not the one that matched the pattern.
build/%.js: %.ts
	@mkdir -p $(@D)
	$(BABEL) $< --out-file $@

build/%.js: %.tsx
	@mkdir -p $(@D)
	$(BABEL_TSX) $< --out-file $@

# Babel compiles files independently; esbuild resolves the imports between them.
dist/main.js: $(JS_OUTPUTS) | dist
	npx esbuild build/main.js \
		--bundle \
		--format=esm \
		--splitting \
		--entry-names=main \
		--chunk-names=chunks/[name]-[hash] \
		--minify \
		--outdir=dist

dist/index.html: index.html dist/styles.css | dist
	cp index.html dist/index.html

# Tailwind scans the sources for class names (@source "../" in input.css)
dist/styles.css: $(STYLE_SOURCES) $(ALL_SOURCES) index.html | dist
	tailwindcss --input styles/input.css --output dist/styles.css --minify

$(BUILD_RS_BIN): build.rs | $(OUT_DIR)
	$(RUSTC) -O $< -o $@

$(BUNDLER_LIB): build/.lint.stamp $(WEB_ASSETS) $(BUILD_RS_BIN) bundler.rs | $(OUT_DIR)
	mkdir -p "$(dir $@)"
	CARGO_MANIFEST_DIR="$(CURDIR)" \
	OUT_DIR="$(OUT_DIR)" \
	BUNDLER_RS="$(CURDIR)/bundler.rs" \
	BUNDLER_LIB="$@" \
	RUSTC="$(RUSTC)" \
	"$(BUILD_RS_BIN)"

lint:
	npx tsc --noEmit

clean:
	rm -rf build dist "$(OUT_DIR)" "$(BUNDLER_LIB)"
