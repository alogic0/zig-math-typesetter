# Test Layout

`conformance.zig` derives coverage from the compile-time command registry. It
checks documentation coverage, representative inline and display structures,
the exact MathML element/attribute contract, hostile source, resource limits,
stable diagnostics, declaration-buffer session creation, and a deterministic
1,024-case arbitrary-input corpus.

Small unit and allocation-failure tests remain next to the Zig source they
exercise. Run all tests with `./build.sh test`, or the cross-module corpus alone
with `./build.sh conformance`.

`tests/fixtures/` remains reserved for attributed external corpora and stable
input fixtures. The current corpus is original to this repository and uses no
third-party fixtures. Do not add external fixtures without recording their
provenance, exact upstream revision, and license.
