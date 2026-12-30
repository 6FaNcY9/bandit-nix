// The laptop's own desktop shell (plan: one bar on top, one menu on the right). Runs as the user service `leiste`
// (default.nix); tools/desktop-probe shows it in a cage.
import Quickshell

ShellRoot {
    readonly property Singleton funk: Funk // listens from the start, so the menu opens with the right words
    readonly property Singleton programme: Programme // the tray icons need their host from the start
    readonly property Singleton meldungen: Konfig.meldungen ? Meldungen : null

    Variants {
        model: Quickshell.screens

        Leiste {}
    }

    LazyLoader { // built anew each time: it always opens the same way
        active: Daten.menueOffen

        Menue {}
    }

    LazyLoader {
        active: Daten.portsOffen

        PortsMenue {}
    }

    LazyLoader {
        active: Daten.hinweis !== ""

        Hinweis {}
    }

    LazyLoader {
        active: Konfig.meldungen && Meldungen.zeigen

        MeldungsFenster {}
    }
}
