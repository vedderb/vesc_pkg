# Bytecode Lite

A small compiler from LispBM functions to bytecode that runs on the VESC. Compiled functions run several times faster than interpreted ones. It needs firmware with bytecode support, of the same LispBM version as the library.

It compiles a subset of LispBM: calls, arithmetic and comparisons, if, cond, and, or, progn and var, let, setq, define, loop, loopwhile, looprange and loopfor with break, and the bufget and bufset functions. A function that uses anything else, such as match, fn, recv, trap, set or macros, is returned unchanged, so the interpreter keeps running it.

Compiling takes about 1 KB of LispBM memory while it runs, and it is freed afterwards.

When loaded, the following extensions are provided

#### ext-bc-lite-compile
```clj
(ext-bc-lite-compile f)
```

Returns f compiled to bytecode, or f unchanged if it cannot be compiled.

#### ext-bc-lite-compile-reason
```clj
(ext-bc-lite-compile-reason f)
```

Returns why f can or cannot be compiled, as a string.

## Example

```clj
(import "pkg::bc-lite@://vesc_packages/lib_bc_lite/bc_lite.vescpkg" 'bc-lite)

(load-native-lib bc-lite)

(defun fib (n) (if (< n 2) n (+ (fib (- n 1)) (fib (- n 2)))))

(ext-bc-lite-compile-reason fib)
> "compiled"

(def fib (ext-bc-lite-compile fib))
(fib 20)
> 6765
```
