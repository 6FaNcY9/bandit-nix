{
  config,
  lib,
  pkgs,
  ...
}: let
  cfgDir = "${config.xdg.configHome}/libreoffice/4/user";

  # One item of the default save-format list: ODT stays the default for
  # Writer; Spreadsheets/Presentations default to OOXML for compatibility.
  # Factory node names verified against upstream officecfg Setup.xcu.
  ooxmlDefault = name: value: ''
    <item oor:path="/org.openoffice.Setup/Office/Factories/org.openoffice.Setup:Factory['${name}']/DefaultFilter">
      <value>${value}</value>
    </item>
  '';

  fuse = path: name: value: ''
    <item oor:path="${path}"><prop oor:name="${name}" oor:op="fuse"><value>${value}</value></prop></item>
  '';

  # Calc/Writer look: "Tabbed" notebookbar, dark, Sifr icons, document colours from Stylix.
  # The notebookbar is picked by its .ui file: Application['X']/Active must equal the mode's CommandArg.
  toolbarMode = "/org.openoffice.Office.UI.ToolbarMode";
  tabbed = app: ''
    ${fuse toolbarMode "Active${app}" "notebookbar.ui"}
    ${fuse "${toolbarMode}/Applications/org.openoffice.Office.UI.ToolbarMode:Application['${app}']" "Active" "notebookbar.ui"}
  '';
  c = config.lib.stylix.colors;
  dark = config.stylix.polarity == "dark";
  # Colour scheme values are decimal ints of 0xRRGGBB.
  schemeColor = entry: hex:
    fuse "/org.openoffice.Office.UI/ColorScheme/ColorSchemes/org.openoffice.Office.UI:ColorScheme['Bandit']/${entry}" "Color"
    (toString (lib.fromHexString (lib.removePrefix "#" hex)));
in {
  # Home Manager has no programs.libreoffice module — the previous version of
  # this file declared one anyway (dead code) and, worse, the file was never
  # imported from home/default.nix, so this repo never installed LibreOffice
  # at all. This module installs the suite directly and manages its
  # configuration via the XCU registry in ~/.config/libreoffice/4/user.
  #
  # The registry file is declarative: Home Manager replaces it on every
  # activation, so options flipped in the GUI survive only until the next
  # rebuild. That trade-off is deliberate — GUI drift resets automatically.
  # NOTE: libreoffice-stable + dictionaries add ~1.5 GB to the home profile.

  home = {
    packages = [
      pkgs.libreoffice-stable
      pkgs.hunspell
      # German spell-checking for the de-DE document locale (igerman98 ships
      # hyph_de_DE patterns, so hyphenation and thesauri come along); English
      # stays available alongside it.
      pkgs.hunspellDicts.de_DE
      pkgs.hunspellDicts.en_US
    ];

    file."${cfgDir}/registrymodifications.xcu".text = ''
      <?xml version="1.0" encoding="UTF-8"?>
      <oor:items xmlns:oor="http://openoffice.org/2001/registry"
                 xmlns:xs="http://www.w3.org/2001/XMLSchema"
                 xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance">

        <!-- Document author metadata — same identity as modules/user/git.nix. -->
        <item oor:path="/org.openoffice.UserProfile/Data">
          <prop oor:name="o" oor:op="fuse">
            <value>29282675+6FaNcY9@users.noreply.github.com</value>
          </prop>
          <prop oor:name="givenname" oor:op="fuse">
            <value>6FaNcY9</value>
          </prop>
        </item>

        <!-- Locale/currency default to German (Europe/Vienna system), UI and
             spell-checking stay English. -->
        <item oor:path="/org.openoffice.Office.Linguistic/General">
          <prop oor:name="DefaultLocale" oor:op="fuse">
            <value>de-DE</value>
          </prop>
          <prop oor:name="UILocale" oor:op="fuse">
            <value>en-US</value>
          </prop>
        </item>

        <!-- Documents never execute macros (level 3 = Very High). -->
        <item oor:path="/org.openoffice.Office.Common/Security/Scripting">
          <prop oor:name="MacroSecurityLevel" oor:op="fuse">
            <value>3</value>
          </prop>
        </item>

        <!-- Default save formats: ODF for text documents, OOXML for
             spreadsheets/presentations (interoperability with MS Office). -->
        ${ooxmlDefault "com.sun.star.text.TextDocument" "writer8"}
        ${ooxmlDefault "com.sun.star.sheet.SpreadsheetDocument" "Calc MS Excel 2007 XML"}
        ${ooxmlDefault "com.sun.star.presentation.PresentationDocument" "Impress MS PowerPoint 2007 XML"}

        <!-- Calm UI (owner picked variant A, 2026-12-19): tabbed bar, dark (light with a light palette), monochrome icons. -->
        ${tabbed "Calc"}
        ${tabbed "Writer"}
        ${fuse "/org.openoffice.Office.Common/Misc" "SymbolStyle" (
        if dark
        then "sifr_dark"
        else "sifr"
      )}
        ${fuse "/org.openoffice.Office.Common/Misc" "ShowTipOfTheDay" "false"}
        ${fuse "/org.openoffice.Office.Common/Appearance" "ApplicationAppearance" (
        if dark
        then "2"
        else "1"
      )}
        ${fuse "/org.openoffice.Office.Common/Appearance" "UseOnlyWhiteDocBackground" "false"}
        ${fuse "/org.openoffice.Office.UI/ColorScheme" "CurrentColorScheme" "Bandit"}
        ${schemeColor "DocColor" c.base00}
        ${schemeColor "AppBackground" c.base01}
        ${schemeColor "DocBoundaries" c.base02}
        ${schemeColor "FontColor" c.base05}
        ${schemeColor "CalcGrid" c.base02}
        ${schemeColor "CalcCellFocus" config.look.focus}
        ${schemeColor "CalcPageBreak" c.base03}
        ${schemeColor "CalcNotesBackground" c.base02}
        ${schemeColor "CalcValue" c.base0D}
        ${schemeColor "CalcText" c.base05}
        ${schemeColor "CalcFormula" c.base0B}
        ${schemeColor "CalcReference" c.base0A}
        ${schemeColor "Links" c.base0D}
      </oor:items>
    '';
  };
}
