{
  config,
  inputs,
  self,
  ...
}:
{
  flake.modules.darwin.gui =
    { config, ... }:
    {
      home-manager.users.${config.my.user.name} =
        {
          config,
          osConfig,
          pkgs,
          lib,
          ...
        }:
        let
          inherit (self.lib) capitalize;
          username = osConfig.my.user.name;
          profileName = "${capitalize username}_Profile";

          # Official Zen icons from github:zen-browser/branding-archive.
          # Swap `zenIconName` for another key to change the icon.
          zenIcons = {
            "Zen-Dark-LightAcc" = "sha256-MG4iVfXU3EPr9UNFQy3mEB0LiOeOzv5Hk7sPo4kBrks=";
            "Zen-Dark-Coral" = "sha256-HkLqprQk2SSQRy2O4wtPvsMATjzJX3zh4w699WsYD/o=";
            "Zen-Color-Twilight" = "sha256-8dH0w8uxj9ACxVjkKRMDIkzFe4JsqqLchSKC9Yz/94s=";
            "Zen-Light-DarkAcc" = "sha256-XHwxwzZcb6EYi2qZ7hlLL9TTPmgrC4DOAzmdk86J7g8=";
            "Zen-3D-Dark" = "sha256-ndFdIc9A5fUzV5RyNus5RzazhprM/NkaaxPi7USGAis=";
          };
          zenIconName = "Zen-3D-Dark";
          zenIcon = pkgs.fetchurl {
            name = "${zenIconName}.icns";
            url = "https://raw.githubusercontent.com/zen-browser/branding-archive/main/Official/ICNS/${zenIconName}.icns";
            hash = zenIcons.${zenIconName};
          };

          # Home Manager copies the .app into ~/Applications on every switch, so
          # the replacement has to run after that copy. Swapping a resource
          # invalidates the signature, and a shallow re-sign leaves the nested
          # helpers on Firefox's Developer ID, so macOS refuses to open the app:
          # the whole bundle has to be sealed again as ad-hoc (`--deep`).
          zenApp = "${config.home.homeDirectory}/Applications/Home Manager Apps/Zen Browser (Twilight).app";

          # TCC (Screen Recording, camera, mic…) remembers an app by its designated
          # requirement. An ad-hoc signature's requirement is its cdhash, which
          # every Zen update changes, so each rebuild asked again. Signing with a
          # stable self-signed identity makes the requirement
          # `identifier … and certificate root = H"…"`, which survives updates.
          # The identity lives in its own keychain with a fixed password so the
          # activation can unlock it non-interactively (also over ssh, where the
          # login keychain is locked). It guards nothing but this local cert.
          signName = "Nix Local Codesign";
          signKeychain = "${config.home.homeDirectory}/Library/Keychains/nix-codesign.keychain-db";
          signKeychainPass = "nix-codesign";
        in
        {
          programs.zen-browser.profiles.${profileName} = {
            keyboardShortcuts = [
              {
                id = "key_selectTab1";
                key = "1";
                modifiers = {
                  alt = true;
                };
              }
              {
                id = "key_selectTab2";
                key = "2";
                modifiers = {
                  alt = true;
                };
              }
              {
                id = "key_selectTab3";
                key = "3";
                modifiers = {
                  alt = true;
                };
              }
              {
                id = "key_selectTab4";
                key = "q";
                modifiers = {
                  alt = true;
                };
              }
              {
                id = "key_selectTab5";
                key = "w";
                modifiers = {
                  alt = true;
                };
              }
              {
                id = "key_selectTab6";
                key = "e";
                modifiers = {
                  alt = true;
                };
              }
              {
                id = "key_selectTab7";
                key = "a";
                modifiers = {
                  alt = true;
                };
              }
              {
                id = "key_selectTab8";
                key = "s";
                modifiers = {
                  alt = true;
                };
              }
              {
                id = "key_selectLastTab";
                key = "d";
                modifiers = {
                  alt = true;
                };
              }
            ];
          };

          home.activation.codesignIdentity = lib.hm.dag.entryAfter [ "writeBoundary" ] /* bash */ ''
            kc="${signKeychain}"
            pw="${signKeychainPass}"
            if [ ! -f "$kc" ]; then
              $DRY_RUN_CMD /usr/bin/security create-keychain -p "$pw" "$kc"
              # No auto-lock timeout.
              $DRY_RUN_CMD /usr/bin/security set-keychain-settings "$kc"
            fi
            if [ -f "$kc" ]; then
              /usr/bin/security unlock-keychain -p "$pw" "$kc"
              if ! /usr/bin/security find-certificate -c "${signName}" "$kc" >/dev/null 2>&1; then
                tmp=$(mktemp -d)
                ${lib.getExe pkgs.openssl} req -x509 -newkey rsa:2048 -nodes -days 36500 \
                  -subj "/CN=${signName}" \
                  -addext "basicConstraints=critical,CA:false" \
                  -addext "keyUsage=critical,digitalSignature" \
                  -addext "extendedKeyUsage=critical,codeSigning" \
                  -keyout "$tmp/key.pem" -out "$tmp/cert.pem" 2>/dev/null
                # macOS `security` can't read OpenSSL 3's default PKCS#12 ciphers.
                ${lib.getExe pkgs.openssl} pkcs12 -export -inkey "$tmp/key.pem" -in "$tmp/cert.pem" \
                  -certpbe PBE-SHA1-3DES -keypbe PBE-SHA1-3DES -macalg sha1 \
                  -passout pass:"$pw" -out "$tmp/id.p12"
                $DRY_RUN_CMD /usr/bin/security import "$tmp/id.p12" -k "$kc" -P "$pw" -T /usr/bin/codesign
                # Let codesign use the key without a GUI prompt.
                $DRY_RUN_CMD /usr/bin/security set-key-partition-list -S apple-tool:,apple: -s -k "$pw" "$kc" >/dev/null
                rm -rf "$tmp"
              fi
            fi
          '';

          home.activation.zenIcon =
            lib.hm.dag.entryAfter [ "linkGeneration" "copyApps" "codesignIdentity" ] /* bash */ ''
              app="${zenApp}"
              # The switch and the home-manager-activation launchd agent (reloaded
              # by the same switch, RunAtLoad) can run this at once; serialise them,
              # or one thins/re-signs files under the other.
              ( lock="$HOME/Library/Caches/hm-zen-sign.lock"
                for _ in $(seq 600); do
                  mkdir "$lock" 2>/dev/null && break
                  # stale lock from a killed run
                  if [ -n "$(find "$lock" -maxdepth 0 -mmin +15 2>/dev/null)" ]; then rmdir "$lock"; fi
                  sleep 1
                done
                trap 'rmdir "$lock" 2>/dev/null' EXIT
                [ -d "$app" ] || exit 0

                # Nothing to do when the icon is in and the bundle is already sealed
                # with our identity (copyApps leaves the bundle alone when Zen's
                # store path didn't change) — also keeps every login from re-signing.
                cert=$(/usr/bin/security find-certificate -c "${signName}" -Z "${signKeychain}" 2>/dev/null \
                  | sed -n 's/^SHA-1 hash: //p' | tr 'A-F' 'a-f')
                if cmp -s ${zenIcon} "$app/Contents/Resources/firefox.icns" \
                  && [ -n "$cert" ] \
                  && /usr/bin/codesign -dr - "$app" 2>&1 | grep -q "certificate leaf = H\"$cert\"" \
                  && /usr/bin/codesign --verify --deep --strict "$app" 2>/dev/null; then
                  exit 0
                fi

                install -m 0644 ${zenIcon} "$app/Contents/Resources/firefox.icns"
                # codesign refuses to re-sign Zen's universal (x86_64+arm64) Mach-Os
                # ("main executable failed strict validation", first at
                # libgkcodecs.dylib) although each slice signs fine, so keep only
                # this Mac's slice. Without this both signings below fail.
                arch=$(/usr/bin/uname -m)
                find "$app" -type f -print0 | while IFS= read -r -d "" f; do
                  if /usr/bin/lipo -archs "$f" 2>/dev/null | grep -q " "; then
                    $DRY_RUN_CMD /usr/bin/lipo "$f" -thin "$arch" -output "$f.thin" \
                      && $DRY_RUN_CMD mv "$f.thin" "$f"
                  fi
                done
                # home-manager activation replaces PATH with nix tools only, so
                # `codesign` has to be addressed absolutely or it silently no-ops.
                if ! $DRY_RUN_CMD /usr/bin/codesign --force --deep --timestamp=none \
                  --keychain "${signKeychain}" --sign "${signName}" "$app" >/dev/null 2>&1; then
                  echo "zen: signing with '${signName}' failed; falling back to ad-hoc (TCC grants won't persist)" >&2
                  $DRY_RUN_CMD /usr/bin/codesign --force --deep --sign - --timestamp=none "$app" \
                    >/dev/null 2>&1 || true
                fi
                touch "$app"
              )
            '';
        };
    };
}
