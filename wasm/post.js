// Throws, as JS Errors, the errors the bindings hand back (takeError in
// imagedecoder_wasm.cpp) rather than throw from inside wasm.
function wrapErrors() {
  const takeError = Module['takeError'];
  delete Module['takeError'];
  const check = (result) => {
    const message = takeError();
    if (message !== null) {
      throw new Error(message);
    }
    return result;
  };
  const C = Module['ImageDecoder'];
  const open = C['open'];
  C['open'] = (...args) => check(open(...args));
  for (const name of ['pushData', 'markComplete', 'rewind', 'decodeNext',
                      'getGainmap', 'listTags', 'getTag']) {
    const method = C.prototype[name];
    C.prototype[name] = function (...args) {
      return check(method.apply(this, args));
    };
  }
}
// Here the bindings are in unless start-up waits on a run dependency, or
// this is a pthread worker (which never gets them).
if (Module['ImageDecoder']) {
  wrapErrors();
} else {
  addOnPostCtor(wrapErrors);
}
