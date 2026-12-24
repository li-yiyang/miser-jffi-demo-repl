# Build the standalone Miser Wasm REPL and ED into build/www/.
# Serve with: python3 -m http.server --directory build/www 8000
#
# The Miser VM, browser runtime, modules, tape compiler and web asset
# helper are cloned from the jffi branch of li-yiyang/miser:
#   MISER_DIR    checkout directory (default: build/miser)
#   MISER_REPO   repository URL
#   MISER_BRANCH branch to build (default: jffi)

MISER_DIR ?= build/miser
MISER_REPO ?= https://github.com/li-yiyang/miser.git
MISER_BRANCH ?= jffi
EMCC ?= emcc
SBCL ?= sbcl

WWW := build/www
MISER_VM := $(MISER_DIR)/build/miser-vm $(MISER_DIR)/build/miser.mir
WASM_VM := $(MISER_VM) -l $(MISER_DIR)/tools/wasm-host.lisp

MODULES_LOCAL := build/modules/miser-gray.tape build/modules/miser-term.tape \
                 build/modules/wasm/jffi.tape build/modules/wasm/jffi-dom.tape
MODULES := $(addprefix $(MISER_DIR)/,$(MODULES_LOCAL))

.PHONY: all site assets check-ed clean update-miser
all: site

site: assets

# Fetch the jffi branch of Miser. Re-run `make update-miser` to force a
# refresh; a normal build reuses the checkout for incremental rebuilds.
$(MISER_DIR)/.git:
	@mkdir -p $(dir $@)
	MISER_REPO="$(MISER_REPO)" MISER_BRANCH="$(MISER_BRANCH)" \
		sh tools/fetch-miser.sh "$(MISER_DIR)"

.PHONY: update-miser
update-miser:
	MISER_REPO="$(MISER_REPO)" MISER_BRANCH="$(MISER_BRANCH)" \
		sh tools/fetch-miser.sh "$(MISER_DIR)"
	rm -f $(MISER_DIR)/.built

# Build Miser's native compiler VM, release world, browser Wasm runtime,
# and the Lisp modules needed by the REPL and ED.
$(MISER_DIR)/.built: $(MISER_DIR)/.git | build
	$(MAKE) -C $(MISER_DIR) EMCC="$(EMCC)" SBCL="$(SBCL)" \
		release-world build/web/miser.js build/web/miser.wasm $(MODULES_LOCAL)
	touch $@

build:
	mkdir -p build

build/miser.mir: $(MISER_DIR)/.built $(MISER_DIR)/src/wasm/filesystem.lisp | build
	cd $(MISER_DIR) && ./build/miser-vm --control-stack-size 16 build/miser.mir \
		-l src/wasm/filesystem.lisp -e '(miser-exe:save-the-world "$(abspath $@)" :exit t :keep-source-locations t :keep-exe nil)'

build/sources: tools/sources.lisp tools/fetch.sh tools/text.editing.patch tools/incrementalist.patch \
               tools/trivial-gray-streams.patch tools/trivial-garbage.patch \
               $(MISER_DIR)/.git | build
	MISER_DIR="$(abspath $(MISER_DIR))" sh tools/fetch.sh
	$(SBCL) --script tools/sources.lisp > $@.tmp
	mv $@.tmp $@

build/repl.tape: src/repl.lisp $(MISER_DIR)/.built | build
	$(WASM_VM) $(MISER_DIR)/tools/build-module.lisp "$(abspath $@)" src/repl.lisp

# Keep dependency builds cached while editing the frontend. No build-host
# paths in the library code, and no ASDF or extra requests on first use.
build/core.tape: build/sources $(MISER_DIR)/.built Makefile
	xargs -n 4096 $(MISER_VM) -e '(setf miser-ext:*source-tracking-policy* nil)' \
		$(MISER_DIR)/tools/build-module.lisp "$(abspath $@)" < "$(abspath build/sources)"

build/ip.tape: build/core.tape tools/spell.lisp $(MISER_DIR)/.built
	xargs -n 4096 $(MISER_VM) -l "$(abspath build/core.tape)" \
		-e '(setf miser-ext:*source-tracking-policy* nil)' \
		$(MISER_DIR)/tools/build-module.lisp "$(abspath $@)" < "$(abspath build/lisp-sources)"

EDITOR := src/ed/gui.lisp src/ed/ed.lisp src/ed/syntax.lisp src/ed/completion.lisp \
          src/ed/commands.lisp src/ed/xterm.lisp
build/ed.tape: $(EDITOR) build/ip.tape build/repl.tape $(MISER_DIR)/.built
	$(WASM_VM) -l "$(abspath build/repl.tape)" -l "$(abspath build/core.tape)" \
		-l "$(abspath build/ip.tape)" $(MISER_DIR)/tools/build-module.lisp \
		"$(abspath build/frontend.tape)" $(EDITOR)
	$(MISER_VM) -e '(miser-ext:concatenate-tapes "$(abspath $@)" (list "$(abspath build/core.tape)" "$(abspath build/ip.tape)" "$(abspath build/frontend.tape)") :if-exists :supersede)'

assets: build/miser.mir build/ed.tape index.html $(MISER_DIR)/.built
	rm -rf $(WWW)
	mkdir -p $(WWW)/js $(WWW)/miser
	cp index.html build/deps/spell-*/english.LICENSE $(WWW)/
	cp $(MISER_DIR)/build/web/miser.wasm $(WWW)/js/
	cp $(MODULES) build/miser.mir build/repl.tape build/ed.tape $(WWW)/miser/
	# Recorded source paths are relative to MISER: and /miser/.
	cd $(MISER_DIR) && tar cf - src/*.lisp src/*/*.lisp | \
		tar xf - -C "$(abspath $(WWW))/miser"
	cp -R src/. $(WWW)/miser/src/
	node $(MISER_DIR)/tools/web-assets.cjs $(MISER_DIR)/build/web/miser.js \
		$(WWW)/miser/* > $(WWW)/js/miser.js
	cd build/deps && tar czf ../www/ed-sources.tar.gz */
	touch $(WWW)/.nojekyll

check-ed: build/ed.tape
	$(WASM_VM) -l "$(abspath build/repl.tape)" -l "$(abspath build/ed.tape)" \
		-l tests/check-ed.lisp

clean:
	rm -rf build
