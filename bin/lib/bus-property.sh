# D-Bus property reading shared by bin/player-controls and bin/bluetooth-avrcp (sourced with `.`, never run alone).
# bus_property <--user|--system> <service> <path> <interface> <property>…: one line per property, as
# busctl writes it (`b true`, `s "Spotify"`, `a{sv} 2 …`); nothing if the service does not answer (5 s max).
bus_property() (   # subshell: `bus` does not leak into the calling script
    bus=$1; shift
    timeout 5 busctl "$bus" get-property "$@" 2>/dev/null
)
