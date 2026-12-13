#!/bin/bash
# Max-hours CPU tiering overlay for power-profiles-daemon (Ryzen 7 5800H).
# Keeps PPD for platform_profile/GNOME integration, overlays caps after PPD settles.
# Battery-first, AC-aware. Stutter tolerated on battery.
#
# Battery (ADP0 offline):
#   power-saver  -> 1.20 GHz / power / boost off / low-power  (max hours)
#   balanced     -> 1.60 GHz / power / boost off / low-power
#   performance  -> 2.10 GHz / balance_power / boost off / low-power
# AC (ADP0 online):
#   power-saver  -> 2.10 GHz / power / boost off / low-power
#   balanced     -> boost (up to 4.46) / balance_performance / boost on / balanced
#   performance  -> 3.20 GHz + boost (up to 4.46) / performance / boost on / performance
#
# NOTE: ryzenadj removed — broken on this machine (Secure Boot, no SMU write).
# NOTE: per-policy boost writes skipped (kernel 7.0 EINVAL bug) — global boost only.

SAVER_BAT_FREQ=1200000
BALANCED_BAT_FREQ=1600000
PERF_BAT_FREQ=2100000
SAVER_AC_FREQ=2100000
BALANCED_AC_FREQ=2600000
MAX_FREQ=$(cat /sys/devices/system/cpu/cpu0/cpufreq/cpuinfo_max_freq)
MIN_FREQ_LOW=403488
MIN_FREQ_HIGH=1102866
AC_ONLINE="/sys/class/power_supply/ADP0/online"
GPU_DPM="/sys/class/drm/card1/device/power_dpm_force_performance_level"
GPU_PPM="/sys/class/drm/card1/device/pp_power_profile_mode"
NVIDIA_GPU="/sys/bus/pci/devices/0000:01:00.0"
NVIDIA_AUDIO="/sys/bus/pci/devices/0000:01:00.1"
ASPM="/sys/module/pcie_aspm/parameters/policy"
OVERRIDE_FILE="/run/power-profile-override"

set_freq() {
    local freq=$1
    for cpu in /sys/devices/system/cpu/cpu*/cpufreq/scaling_max_freq; do
        echo "$freq" > "$cpu" 2>/dev/null
    done
}

set_min() {
    local freq=$1
    for cpu in /sys/devices/system/cpu/cpu*/cpufreq/scaling_min_freq; do
        echo "$freq" > "$cpu" 2>/dev/null
    done
}

set_boost() {
    echo "$1" > /sys/devices/system/cpu/cpufreq/boost 2>/dev/null
}

set_epp() {
    local pref=$1
    for f in /sys/devices/system/cpu/cpu*/cpufreq/energy_performance_preference; do
        echo "$pref" > "$f" 2>/dev/null
    done
}

set_gov() {
    local gov=$1
    for f in /sys/devices/system/cpu/cpu*/cpufreq/scaling_governor; do
        echo "$gov" > "$f" 2>/dev/null
    done
}

# NOTE: platform_profile is NEVER written here. PPD watches that sysfs node
# and syncs ActiveProfile to match external changes (firmware/hotkey sync),
# so forcing it would snap any taskbar toggle back to power-saver.
# PPD owns platform_profile; we only overlay scaling_*, EPP, governor, boost.
set_platform() {
    :
}

set_gpu() {
    local level=$1
    local mode=$2
    if [ -f "$GPU_DPM" ]; then
        echo "$level" > "$GPU_DPM" 2>/dev/null
    fi
    if [ -f "$GPU_PPM" ] && [ -n "$mode" ]; then
        echo "$mode" > "$GPU_PPM" 2>/dev/null
    fi
}

set_nvidia() {
    local state=$1
    if [ "$state" = "off" ]; then
        [ -d "$NVIDIA_GPU" ] && echo auto > "$NVIDIA_GPU/power/control" 2>/dev/null
        [ -d "$NVIDIA_AUDIO" ] && echo auto > "$NVIDIA_AUDIO/power/control" 2>/dev/null
    else
        [ -d "$NVIDIA_GPU" ] && echo on > "$NVIDIA_GPU/power/control" 2>/dev/null
        [ -d "$NVIDIA_AUDIO" ] && echo on > "$NVIDIA_AUDIO/power/control" 2>/dev/null
    fi
}

set_aspm() {
    local mode=$1
    if [ -f "$ASPM" ]; then
        echo "$mode" > "$ASPM" 2>/dev/null
    fi
}

get_profile() {
    local o
    if [ -s "$OVERRIDE_FILE" ]; then
        o=$(cat "$OVERRIDE_FILE" 2>/dev/null)
        case "$o" in
            power-saver|balanced|performance) echo "$o"; return ;;
        esac
    fi
    powerprofilesctl get 2>/dev/null
}

is_on_ac() {
    [ "$(cat "$AC_ONLINE" 2>/dev/null)" = "1" ]
}

apply_profile() {
    local profile=$1
    local ac="bat"
    is_on_ac && ac="ac"

    if [ "$ac" = "bat" ]; then
        # --- BATTERY: max hours, stutter OK, boost always off ---
        if [ "$profile" = "power-saver" ]; then
            set_nvidia off
            set_aspm "powersupersave"
            set_boost 0
            set_gov "powersave"
            set_min "$MIN_FREQ_LOW"
            set_freq "$SAVER_BAT_FREQ"
            set_epp "power"
            set_platform "low-power"
            set_gpu "low" "3"
            echo "bat/power-saver: 1.20GHz | EPP power | boost off | low-power"
        elif [ "$profile" = "balanced" ]; then
            set_nvidia off
            set_aspm "powersupersave"
            set_boost 0
            set_gov "powersave"
            set_min "$MIN_FREQ_LOW"
            set_freq "$BALANCED_BAT_FREQ"
            set_epp "power"
            set_platform "low-power"
            set_gpu "low" ""
            echo "bat/balanced: 1.60GHz | EPP power | boost off | platform=PPD"
        else
            set_nvidia off
            set_aspm "powersupersave"
            set_boost 0
            set_gov "powersave"
            set_min "$MIN_FREQ_LOW"
            set_freq "$PERF_BAT_FREQ"
            set_epp "balance_power"
            set_platform "low-power"
            set_gpu "low" ""
            echo "bat/performance: 2.10GHz | EPP balance_power | boost off | platform=PPD"
        fi
    else
        # --- AC: full speed ---
        if [ "$profile" = "power-saver" ]; then
            set_nvidia off
            set_aspm "powersupersave"
            set_boost 0
            set_gov "powersave"
            set_min "$MIN_FREQ_LOW"
            set_freq "$SAVER_AC_FREQ"
            set_epp "power"
            set_platform "low-power"
            set_gpu "low" "3"
            echo "ac/power-saver: 2.10GHz | EPP power | boost off"
        elif [ "$profile" = "balanced" ]; then
            set_nvidia off
            set_aspm "powersupersave"
            # Boost on for AC balanced: CPU-side MoE experts (local Qwen4) gain
            # ~+10% decode from boost (measured 2026-12-13). cpuinfo_max_freq is
            # read after boost is enabled, so it is the boost ceiling (4.46 GHz).
            set_boost 1
            set_gov "powersave"
            set_min "$MIN_FREQ_LOW"
            set_freq "$(cat /sys/devices/system/cpu/cpu0/cpufreq/cpuinfo_max_freq)"
            set_epp "balance_performance"
            set_platform "balanced"
            set_gpu "low" ""
            echo "ac/balanced: boost(4.46) | EPP balance_performance | boost on"
        else
            set_nvidia on
            set_aspm "default"
            set_boost 1
            set_gov "performance"
            set_min "$MIN_FREQ_LOW"
            set_freq "$MAX_FREQ"
            set_epp "performance"
            set_platform "performance"
            set_gpu "auto" ""
            echo "ac/performance: 3.20GHz+boost(4.46) | EPP performance | boost on"
        fi
    fi
}

sleep 8
apply_profile "$(get_profile)"

LAST_STATE=""
while true; do
    PROFILE=$(get_profile)
    if is_on_ac; then AC="ac"; else AC="bat"; fi
    STATE="$PROFILE/$AC"
    if [ "$STATE" != "$LAST_STATE" ] && [ -n "$PROFILE" ]; then
        sleep 2
        PROFILE=$(get_profile)
        if is_on_ac; then AC="ac"; else AC="bat"; fi
        STATE="$PROFILE/$AC"
        if [ "$STATE" != "$LAST_STATE" ]; then
            LAST_STATE="$STATE"
            apply_profile "$PROFILE"
        fi
    fi
    sleep 5
done
