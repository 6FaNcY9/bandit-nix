# checks.werkzeuge: the owner's tool registry (tools/werkzeuge.txt, read by `wie`) stays complete and true.
#  1) every ~/.local/bin entry of the laptop's home-manager has a registry line or an exception (tools/werkzeuge.ausnahmen);
#  2) every line with hilfe=ok and quelle hm|paket: the built program's `X --hilfe` runs here (empty HOME, no network,
#     5 s): exit 0, first line starts with "X ", a "Beispiel:" line, at most 15 lines;
#  3) every line has 6 fields and an example (wie warns on a broken line; a warning fails the check);
#  4) hilfe=offen only for the tools that were there before the rule (altOffen): a new tool needs --hilfe.
{
  pkgs,
  lib,
  # the laptop's home-manager home.file and the packages on its PATH (system + home)
  homeFiles,
  packages,
}: let
  felder = l: map lib.trim (lib.splitString "|" l);
  zeilen =
    lib.filter (f: lib.length f == 6) (map felder (lib.filter (l: l != "" && !lib.hasPrefix "#" l)
        (map lib.trim (lib.splitString "\n" (builtins.readFile ../tools/werkzeuge.txt)))));
  hmBin =
    lib.listToAttrs (map (f: lib.nameValuePair (lib.removePrefix ".local/bin/" f.target) f.source)
      (lib.filter (f: lib.hasPrefix ".local/bin/" f.target) (lib.attrValues homeFiles)));
  programm = f: let
    name = lib.elemAt f 0;
    paket = lib.findFirst (p: lib.getName p == name) null packages;
  in
    if lib.elemAt f 4 == "hm"
    then hmBin.${name} or "FEHLT"
    else if paket == null
    then "FEHLT"
    else "${paket}/bin/${name}";
  mitHilfe = lib.filter (f: lib.elemAt f 5 == "ok" && lib.elem (lib.elemAt f 4) ["hm" "paket"]) zeilen;
  laufen = pkgs.writeText "werkzeuge-laufen" (lib.concatMapStrings (f: "${lib.elemAt f 0}\t${programm f}\n") mitHilfe);
  hmNamen = pkgs.writeText "werkzeuge-hm" (lib.concatLines (lib.attrNames hmBin));
  env = "${pkgs.coreutils}/bin/env";
  # Tools from before the rule (2026-12-18). Only shrink this list: a name leaves it when its --hilfe is ok.
  altOffen = ["handy-finden" "pc-admin" "botchef" "lage" "ki" "cockpit" "werkbank" "auslagern"];
  neuOffen = lib.filter (n: !lib.elem n altOffen) (map lib.head (lib.filter (f: lib.elemAt f 5 == "offen") zeilen));
in
  pkgs.runCommand "werkzeuge-check" {nativeBuildInputs = with pkgs; [bash coreutils gnugrep gnused gawk python3];} ''
    reg=${../tools/werkzeuge.txt} aus=${../tools/werkzeuge.ausnahmen} fail=0
    # 4) a new tool cannot park itself as hilfe=offen
    for n in ${lib.escapeShellArgs neuOffen}; do echo "$n: hilfe=offen gilt nur für alte Tools, ein neues braucht --hilfe"; fail=1; done
    # 3) format: wie loads the list and warns on every broken line
    HOME=$TMPDIR WIE_LISTE=$reg python3 ${../tools/wie.py} >/dev/null 2>err
    if [ -s err ]; then cat err; fail=1; fi
    namen=$(grep -vE '^\s*(#|$)' $reg | cut -d'|' -f1 | tr -d ' ')
    muster=$(grep -vE '^\s*(#|$)' $aus | awk '{print $1}')
    # 1) every home-manager ~/.local/bin entry is known
    set -f # the exceptions are globs: never expand them against files here
    while read -r n; do
      grep -qxF "$n" <<<"$namen" && continue
      bekannt=0
      for m in $muster; do
        if [[ $n == $m ]]; then bekannt=1; fi
      done
      ((bekannt)) || { echo "$n: in ~/.local/bin, aber keine Zeile in werkzeuge.txt oder werkzeuge.ausnahmen"; fail=1; }
    done <${hmNamen}
    set +f
    # 2) --hilfe of every hilfe=ok tool, on a copy (/usr/bin/env does not exist in the sandbox)
    mkdir bin; bd=$PWD/bin
    while IFS=$'\t' read -r n b; do
      if [ "$b" = FEHLT ]; then echo "$n: hilfe=ok, aber kein gebautes Programm gefunden"; fail=1; continue; fi
      cp "$b" "bin/$n"; chmod u+w "bin/$n"; sed -i '1s|/usr/bin/env|${env}|' "bin/$n"
      h=$(mktemp -d); rc=0
      txt=$(cd "$h" && HOME=$h timeout 5 "$bd/$n" --hilfe </dev/null 2>"$h.err") || rc=$?
      if ((rc != 0)); then echo "$n --hilfe: Exit $rc: $(head -c 300 "$h.err")"; fail=1; continue; fi
      [[ $(head -1 <<<"$txt") == "$n "* ]] || { echo "$n --hilfe: erste Zeile beginnt nicht mit '$n '"; fail=1; }
      grep -qE '^\s*Beispiel:' <<<"$txt" || { echo "$n --hilfe: keine Zeile 'Beispiel:'"; fail=1; }
      (($(wc -l <<<"$txt") <= 15)) || { echo "$n --hilfe: mehr als 15 Zeilen"; fail=1; }
    done <${laufen}
    ((fail == 0))
    touch "$out"
  ''
