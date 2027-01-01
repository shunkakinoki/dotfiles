function _macr_function --description "Reset or inspect Wi-Fi MAC rotation state"
    set -l state_dir /var/db/wifi-mac-rotation
    if set -q WIFI_MAC_ROTATION_STATE_DIR; and test -n "$WIFI_MAC_ROTATION_STATE_DIR"
        set state_dir $WIFI_MAC_ROTATION_STATE_DIR
    end

    switch "$argv[1]"
        case '' reset
            if not test -e "$state_dir"
                echo "wifi-mac-rotation state already clear"
                return 0
            end
            if test (uname) = Darwin
                sudo rm -rf -- "$state_dir"
            else
                rm -rf -- "$state_dir"
            end
            echo "Reset wifi-mac-rotation state; next connectivity check will re-arm from now"
        case status
            if test -f "$state_dir/state"
                cat "$state_dir/state"
            else
                echo "wifi-mac-rotation state: clear"
            end
        case '*'
            echo "Usage: macr [reset|status]" >&2
            return 1
    end
end
