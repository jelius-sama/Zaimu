# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Jelius Basumatary <personal@jelius.dev>

RUSTC        ?= rustc
OUT_DIR      ?= $(CURDIR)/build/rust
BUNDLER_LIB  ?= $(OUT_DIR)/libweb_bundler.a
BUILD_RS_BIN := $(OUT_DIR)/web_build_rs

PAGE_SOURCES      := $(wildcard pages/*.tsx)
PAGE_OUTPUTS      := $(patsubst pages/%.tsx,build/pages/%.js,$(PAGE_SOURCES))
COMPONENT_SOURCES := $(wildcard components/*.tsx)
COMPONENT_OUTPUTS := $(patsubst components/%.tsx,build/components/%.js,$(COMPONENT_SOURCES))
STYLE_SOURCES     := styles/input.css styles/shadcn.css styles/tw-animate.css
WEB_ASSETS        := dist/index.html dist/main.js dist/styles.css

.PHONY: all assets bundler pages components lint clean

all: bundler

assets: build/.lint.stamp $(WEB_ASSETS)

bundler: $(BUNDLER_LIB)

pages: $(PAGE_OUTPUTS)

components: $(COMPONENT_OUTPUTS)

build dist $(OUT_DIR):
	mkdir -p $@

build/.lint.stamp: main.tsx utils.ts finance.ts $(PAGE_SOURCES) $(COMPONENT_SOURCES) $(wildcard tsconfig.json) | build
	npx tsc --noEmit
	touch $@

build/main.js: main.tsx | build
	npx babel main.tsx \
		--out-file build/main.js \
		--presets @babel/preset-typescript \
		--plugins @solidjs/babel-plugin

build/utils.js: utils.ts | build
	npx babel utils.ts \
		--out-file build/utils.js \
		--presets @babel/preset-typescript

build/finance.js: finance.ts | build
	npx babel finance.ts \
		--out-file build/finance.js \
		--presets @babel/preset-typescript

build/pages/%.js: pages/%.tsx
	mkdir -p $(dir $@)
	npx babel $< \
		--out-file $@ \
		--presets @babel/preset-typescript \
		--plugins @solidjs/babel-plugin

build/components/%.js: components/%.tsx
	mkdir -p $(dir $@)
	npx babel $< \
		--out-file $@ \
		--presets @babel/preset-typescript \
		--plugins @solidjs/babel-plugin

dist/main.js: build/main.js build/utils.js build/finance.js $(PAGE_OUTPUTS) $(COMPONENT_OUTPUTS) | dist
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

dist/styles.css: $(STYLE_SOURCES) main.tsx utils.ts $(PAGE_SOURCES) $(COMPONENT_SOURCES) | dist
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
