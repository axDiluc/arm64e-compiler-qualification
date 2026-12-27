# ARM64e compiler qualification

Compile-only, synthetic C tests for the ordinary and authenticated-null pointer
authentication schemas. No binaries are executed, no kernel or firmware sources,
device information, or proprietary system images are included. The four-operand
probe checks syntax and emitted LLVM IR/assembly. A different valid lowering
requires manual review; a passing probe is not a full kernel build or device test.

Run the manually dispatched qualification workflow on the standard macOS runner.
The workflow prints toolchain version and only the small synthetic probe results.