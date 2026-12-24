# Deine Einstellungen für den Alltag-Browser (LibreWolf, Profil "default").
# Eine Zeile = ein Schalter aus about:config. Ändern, speichern, neu bauen, LibreWolf neu starten.
# Diese Werte gewinnen bei jedem Start: Was hier steht, änderst du hier und nicht in about:config.
{
  # Aussehen
  "toolkit.legacyUserProfileCustomizations.stylesheets" = true; # userchrome.css wird geladen
  "browser.compactmode.show" = true; # zeigt "Kompakt" im Menü "Symbolleiste anpassen"
  "browser.uidensity" = 1; # 0 = normal, 1 = kompakt, 2 = groß (Touch)

  # Logins
  "privacy.clearOnShutdown_v2.cookiesAndStorage" = false; # Logins bleiben nach dem Schließen (true = alles abmelden)

  # Netz
  "network.trr.mode" = 5; # kein eigenes DNS im Browser, das System-DNS gilt
  "dom.security.https_only_mode.upgrade_local" = false; # lokale Seiten wie http://127.0.0.1:8899 bleiben http

  # Suche: Tippen in der Adresszeile sendet nichts, erst Enter
  "browser.search.suggest.enabled" = false; # keine Vorschläge aus dem Netz
  "browser.urlbar.suggest.searches" = false; # dasselbe für die Adresszeile

  # Schutz
  "privacy.resistFingerprinting" = true; # Seiten erkennen dich schwerer (false = Dark Mode und Zeitzone stimmen wieder)
}
