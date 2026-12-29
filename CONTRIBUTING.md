# Contributing

Pull requests are welcome. For decoding bugs, open an issue with the image and
your platform.

## Building and testing

See [Building](README.md#building) in the README. CI runs the decoder tests on
Linux. For a quick check before opening a pull request:

```sh
sh tools/run-tests.sh build/fakeroot/bin/imagedecoder-cli
```

[tools/TESTING.md](tools/TESTING.md) has the requirements and the full suite,
including the sanitizer, fuzzing, Android and WebAssembly checks. Run the ones
that cover your change, and say which you ran. The WebAssembly smoke test needs
Node 26 or newer: older versions accept modules that Chrome rejects.

## Changing dependencies

Versions are pinned in `cmake/` and `jxlrs/`. If you change how a dependency is
built, such as its compiler flags, increase `IMAGEDECODER_DEPS_REVISION` in
`CMakeLists.txt`, or builds will keep downloading the old prebuilt binaries.
