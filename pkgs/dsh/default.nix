# DeepSeek Harness (`dsh`) from the npm registry, pinned by package-lock.json.
# Update: change the version in package.json, run
# `npm install --package-lock-only --ignore-scripts` here, then refresh npmDepsHash.
{
  lib,
  stdenv,
  stdenvNoCC,
  buildNpmPackage,
  fetchurl,
  autoPatchelfHook,
  makeWrapper,
}: let
  # node-addon-require-builtin 0.1.10 does not recognise Node builds from nixpkgs
  # ("Unsupported/no-getter"), so dsh runs on the official binary.
  nodeVersion = "24.22.3";
  nodeDist =
    {
      x86_64-linux = {
        arch = "x64";
        sha256 = "4f2b175a6d53a5c617a80dba2676238a0688cef28c6da4eba35c7d844e66fcfb";
      };
      aarch64-linux = {
        arch = "arm64";
        sha256 = "6e51a2ada00f0011cc266f65d98922b403d7ad88f809ca2aa615a5fe1ce6e86c";
      };
    }
    .${
      stdenv.hostPlatform.system
    };
  node = stdenvNoCC.mkDerivation {
    pname = "nodejs-official";
    version = nodeVersion;
    src = fetchurl {
      url = "https://nodejs.org/dist/v${nodeVersion}/node-v${nodeVersion}-linux-${nodeDist.arch}.tar.xz";
      inherit (nodeDist) sha256;
    };
    nativeBuildInputs = [autoPatchelfHook];
    buildInputs = [stdenv.cc.cc.lib];
    dontStrip = true;
    installPhase = ''
      install -Dm755 bin/node $out/bin/node
    '';
  };
in
  buildNpmPackage {
    pname = "dsh";
    version = (lib.importJSON ./package.json).version;
    src = lib.fileset.toSource {
      root = ./.;
      fileset = lib.fileset.unions [./package.json ./package-lock.json];
    };
    npmDepsHash = "sha256-BIVspTYY4BjzXWOPZG42WSq1QZ52zKHvX3VwITYwKj8=";
    dontNpmBuild = true;
    dontStrip = true;

    nativeBuildInputs = [autoPatchelfHook makeWrapper];
    buildInputs = [stdenv.cc.cc.lib];
    # The packages ship musl builds next to the glibc ones; they are never loaded here.
    autoPatchelfIgnoreMissingDeps = ["libc.musl-*" "ld-musl-*"];

    installPhase = ''
      runHook preInstall
      mkdir -p $out/lib/dsh
      cp -r node_modules $out/lib/dsh/
      makeWrapper ${node}/bin/node $out/bin/dsh \
        --add-flags $out/lib/dsh/node_modules/@deepseek-ai/dsh/lib/bin.js \
        --set-default DSH_TELEMETRY_MODE DISABLED \
        --run 'key=/run/secrets/deepseek_api_key; if [ -z "''${DEEPSEEK_API_KEY:-}" ] && [ -r "$key" ]; then DEEPSEEK_API_KEY=$(<"$key"); export DEEPSEEK_API_KEY; fi; unset key'
      runHook postInstall
    '';

    doInstallCheck = true;
    installCheckPhase = ''
      runHook preInstallCheck
      # Booting a profile loads the addon that rejects nixpkgs' Node; --version does not.
      export DSH_HOME=$TMPDIR/dsh-home
      test "$($out/bin/dsh --version)" = "$version"
      $out/bin/dsh headless --help >/dev/null
      runHook postInstallCheck
    '';

    passthru = {inherit node;};

    meta = {
      description = "DeepSeek Harness: terminal and browser agent for DeepSeek models";
      homepage = "https://github.com/deepseek-ai/deepseek-harness";
      license = lib.licenses.mit;
      mainProgram = "dsh";
      platforms = ["x86_64-linux" "aarch64-linux"];
    };
  }
