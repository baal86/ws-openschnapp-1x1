# Use with ps.callPackage ./nix/averif.nix { } in extra-python-packages.
{
  buildPythonPackage,
  fetchurl,
  hatchling,
  numpy,
  pandas,
  pyarrow,
  pyyaml,
  pydantic,
  matplotlib,
}:

let
  psf-parser = buildPythonPackage {
    pname = "psf-parser";
    version = "0.2.1";
    format = "wheel";

    src = fetchurl {
      url = "https://files.pythonhosted.org/packages/e6/1f/5553b3913385143ccfbb8cbe77950721768d6b3520a97775197b79538826/psf_parser-0.2.1-py3-none-any.whl";
      hash = "sha256-fNGm5k73uGGifHQZ5SpZ92AILvQ3qsa6f5SMpcPwqB0=";
    };
  };
in
buildPythonPackage {
  pname = "averif";
  version = "0.1.1";
  pyproject = true;

  src = fetchurl {
    name = "averif-0.1.1.tar.gz";
    url = "https://codeload.github.com/themperek/averif/tar.gz/e90bd77ade7a08ad43c4ed1c37c3100337a51ea6";
    hash = "sha256-oUMsfugGz/yQ6CCu6kV+DyaMQ6j74f56k6kxKZJTlwA=";
  };

  build-system = [ hatchling ];
  dependencies = [
    numpy
    pandas
    pyarrow
    pyyaml
    pydantic
    matplotlib
    psf-parser
  ];

  doCheck = false;
  pythonImportsCheck = [ "averif" ];
}
