# Deine Einstellungen für den Hack-Browser (LibreWolf, Profil "hack", Taste Super+Strg+W).
# Eine Zeile = ein Schalter aus about:config. Ändern, speichern, neu bauen, hack-browser neu starten.
# Diese Werte gewinnen bei jedem Start. Der Alltag-Browser hat seine eigene Datei: einstellungen.nix
{
  # Proxy: alles geht durch Burp, Caido oder mitmproxy. Läuft keiner, lädt nichts.
  "network.proxy.type" = 1; # 1 = fester Proxy, 0 = kein Proxy
  "network.proxy.http" = "127.0.0.1";
  "network.proxy.http_port" = 8080;
  "network.proxy.ssl" = "127.0.0.1"; # dasselbe für https
  "network.proxy.ssl_port" = 8080;
  "network.proxy.no_proxies_on" = ""; # keine Ausnahmen
  "network.proxy.allow_hijacking_localhost" = true; # auch localhost geht durch den Proxy
  "network.proxy.testing_localhost_is_secure_when_hijacked" = true; # localhost gilt trotzdem als sicher, wie ohne Proxy
  "network.proxy.failover_direct" = false; # Proxy weg: nicht am Proxy vorbei laden
  "network.proxy.allow_bypass" = false; # auch der Browser selbst darf nicht am Proxy vorbei

  # Nichts am Proxy vorbei
  "media.peerconnection.ice.proxy_only" = true; # WebRTC (Video-Anrufe) nur über den Proxy
  "network.trr.mode" = 5; # kein eigenes DNS im Browser, der Proxy fragt nach Namen
  "network.dns.disablePrefetch" = true; # Namen nicht im Voraus nachschlagen
  "network.dns.disablePrefetchFromHTTPS" = true;
  "network.dns.native_https_query" = false; # keine Extra-DNS-Fragen für https
  "network.prefetch-next" = false; # Seiten nicht im Voraus laden
  "network.http.speculative-parallel-limit" = 0; # keine Verbindungen auf Verdacht
  "network.http.http3.enable" = false; # HTTP/3 läuft über UDP, das kann der Proxy nicht
  "network.captive-portal-service.enabled" = false; # kein Test auf Hotel-WLAN
  "network.connectivity-service.enabled" = false; # kein Test auf Internet

  # Ziele verhalten sich normal
  "dom.security.https_only_mode" = false; # http bleibt http
  "dom.security.https_first" = false;
  "dom.security.https_first_schemeless" = false; # Adresse ohne http:// wird nicht zu https
  "privacy.resistFingerprinting" = false; # Zeitzone, Fenster-Größe und Browser-Kennung sind echt
  "privacy.fingerprintingProtection" = false;
  "browser.contentblocking.features.strict" = ""; # Tracking-Schutz wie im normalen Firefox; "streng" ändert Adressen und Header
  "security.cert_pinning.enforcement_level" = 1; # dein Proxy-Zertifikat gilt auch bei Seiten mit festem Zertifikat

  # Aussehen: der rote Rand kommt aus hack-userchrome.css
  "toolkit.legacyUserProfileCustomizations.stylesheets" = true;
  "browser.compactmode.show" = true;
  "browser.uidensity" = 1; # 0 = normal, 1 = kompakt, 2 = groß (Touch)

  # Erweiterungen
  "extensions.autoDisableScopes" = 0; # die mitgelieferten Erweiterungen sind sofort an
  "xpinstall.signatures.required" = false; # deine eigene Erweiterung bandit-hack hat keine Mozilla-Unterschrift
  "extensions.install.requireBuiltInCerts" = false; # Erweiterungen laden auch durch den Proxy (mit deinem Zertifikat)

  # Logins
  "privacy.clearOnShutdown_v2.cookiesAndStorage" = true; # beim Schließen alles abmelden (false = Logins bleiben)

  # Suche: Tippen in der Adresszeile sendet nichts, erst Enter
  "browser.search.suggest.enabled" = false;
  "browser.urlbar.suggest.searches" = false;
}
