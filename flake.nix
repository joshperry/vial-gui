{
  description = "Vial - Open-source GUI for configuring your keyboard in real time";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-25.11";
  };

  outputs = { self, nixpkgs }:
    let
      supportedSystems = [ "x86_64-linux" "aarch64-linux" ];
      forAllSystems = nixpkgs.lib.genAttrs supportedSystems;

      # Vial's fork of cython-hidapi that provides the 'hidraw' module on Linux
      mkVialHidapi = pkgs: pkgs.python3Packages.buildPythonPackage {
        pname = "hidapi";
        version = "0.14.0-vial";
        format = "setuptools";

        src = pkgs.fetchFromGitHub {
          owner = "vial-kb";
          repo = "cython-hidapi";
          rev = "fa31fd46e709ac4adba80bd516b1290dd56f43e9";
          hash = "sha256-JVaMQG419qeJ6jP40DuSI15YzT2rJF+ZJ6nD56EHyIA=";
        };

        buildInputs = [ pkgs.hidapi pkgs.libusb1 pkgs.udev ];
        nativeBuildInputs = with pkgs.python3Packages; [ cython setuptools ];

        postPatch = ''
          substituteInPlace setup.py \
            --replace-fail "system_hidapi = 0" "system_hidapi = 1" \
            --replace-fail "setup_requires = ['Cython==0.29.25']," "" \
            --replace-fail ", 'chid.pxd'" "" \
            --replace-fail "hidapi_include = os.path.join(hidapi_topdir, 'hidapi')" \
                           "hidapi_include = '${pkgs.hidapi}/include/hidapi'" \
            --replace-fail "'/usr/include/libusb-1.0'" \
                           "'${pkgs.libusb1.dev}/include/libusb-1.0'"
        '';

        doCheck = false;
      };

      # Common python environment builder
      mkPythonEnv = pkgs: extras: pkgs.python3.withPackages (ps: [
        ps.pyqt5
        (mkVialHidapi pkgs)
        ps.simpleeval
        ps.certifi
      ] ++ extras ps);

    in {
      devShells = forAllSystems (system:
        let
          pkgs = nixpkgs.legacyPackages.${system};
        in {
          default = pkgs.mkShell {
            packages = [ (mkPythonEnv pkgs (ps: [ ps.pytest ps.pytest-qt ps.keyboard ])) ];

            shellHook = ''
              export PYTHONPATH="$PWD/src/main/python''${PYTHONPATH:+:$PYTHONPATH}"
              export QT_QPA_PLATFORM_PLUGIN_PATH="${pkgs.qt5.qtbase.bin}/lib/qt-${pkgs.qt5.qtbase.version}/plugins"

              echo ""
              echo "vial-gui dev shell"
              echo ""
              echo "  Run GUI:     cd src/main/python && python main.py"
              echo "  Run tests:   cd src/main/python && python -m unittest discover -s test"
              echo ""
              echo "udev rule for HID access (add to configuration.nix):"
              echo '  services.udev.extraRules = '"'"'KERNEL=="hidraw*", SUBSYSTEM=="hidraw", MODE="0666", TAG+="uaccess", TAG+="udev-acl"'"'"';'
              echo ""
            '';
          };
        }
      );

      packages = forAllSystems (system:
        let
          pkgs = nixpkgs.legacyPackages.${system};
          pythonEnv = mkPythonEnv pkgs (_: []);
        in {
          default = pkgs.stdenv.mkDerivation {
            pname = "vial";
            version = "0.7.5-dev";

            src = ./.;

            patches = [ ./nix/remove-fbs-runtime.patch ];

            nativeBuildInputs = with pkgs; [
              makeWrapper
              qt5.wrapQtAppsHook
              xvfb-run
            ];

            dontBuild = true;
            buildInputs = [ pythonEnv ];

            doCheck = true;
            nativeCheckInputs = with pkgs.python3Packages; [ pytest pytest-qt ];
            checkPhase = ''
              xvfb-run ${pythonEnv}/bin/python -m unittest discover -s src/main/python/test -t src/main/python
            '';

            installPhase = ''
              runHook preInstall

              mkdir -p $out/lib/vial $out/bin
              cp -r src/main/python/* $out/lib/vial/
              cp -r src/main/resources/base $out/lib/vial/resources

              makeWrapper ${pythonEnv}/bin/python $out/bin/vial \
                --add-flags "$out/lib/vial/main.py" \
                --prefix PYTHONPATH : "$out/lib/vial"

              makeWrapper ${pythonEnv}/bin/python $out/bin/vial-cli \
                --add-flags "$out/lib/vial/cli.py" \
                --prefix PYTHONPATH : "$out/lib/vial"

              mkdir -p $out/etc/udev/rules.d
              echo 'KERNEL=="hidraw*", SUBSYSTEM=="hidraw", MODE="0666", TAG+="uaccess", TAG+="udev-acl"' \
                > $out/etc/udev/rules.d/92-vial.rules

              runHook postInstall
            '';

            dontWrapQtApps = true;
            postFixup = ''
              wrapQtApp $out/bin/vial
            '';

            meta = with pkgs.lib; {
              description = "Open-source GUI for configuring your keyboard in real time";
              homepage = "https://get.vial.today";
              license = licenses.gpl2Plus;
              mainProgram = "vial";
              platforms = platforms.linux;
            };
          };
        }
      );
    };
}
