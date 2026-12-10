{
  lib,
  buildPythonApplication,
  setuptools,
  textual,
  psutil,
  pytestCheckHook,
  pytest-asyncio,
}:
buildPythonApplication {
  pname = "labdash";
  version = "0.1.0";
  pyproject = true;
  src = lib.cleanSource ./.;
  build-system = [setuptools];
  dependencies = [textual psutil];
  nativeCheckInputs = [pytestCheckHook pytest-asyncio];
  meta.mainProgram = "labdash";
}
