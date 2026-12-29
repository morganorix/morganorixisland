# Bluetooth address check shared by the bin/bluetooth-* scripts (sourced with `.`, never run alone).
# bluetooth_addr <script name> <address>: exits with code 2 if the address is not XX:XX:XX:XX:XX:XX.
bluetooth_addr() {
    case "$2" in
        [0-9A-Fa-f][0-9A-Fa-f]:[0-9A-Fa-f][0-9A-Fa-f]:[0-9A-Fa-f][0-9A-Fa-f]:[0-9A-Fa-f][0-9A-Fa-f]:[0-9A-Fa-f][0-9A-Fa-f]:[0-9A-Fa-f][0-9A-Fa-f]) ;;
        *) echo "$1 : adresse invalide" >&2; exit 2 ;;
    esac
}
