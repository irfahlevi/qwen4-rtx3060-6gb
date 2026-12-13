import Gio from 'gi://Gio';
import GLib from 'gi://GLib';
import Clutter from 'gi://Clutter';
import St from 'gi://St';

import {Extension} from 'resource:///org/gnome/shell/extensions/extension.js';
import * as Main from 'resource:///org/gnome/shell/ui/main.js';
import {QuickToggle} from 'resource:///org/gnome/shell/ui/quickSettings.js';

const STATE = GLib.build_filenamev([
    GLib.get_home_dir(), '.local', 'state', 'qwen4', 'state',
]);
const TOGGLE = GLib.build_filenamev([
    GLib.get_home_dir(), '.local', 'bin', 'qwen4-toggle',
]);

export default class Qwen4Extension extends Extension {
    enable() {
        this._busy = false;
        this._file = Gio.File.new_for_path(STATE);
        this._button = new QuickToggle({
            title: 'Qwen 4',
            iconName: 'computer-symbolic',
            subtitle: 'Off',
            toggleMode: false,
            accessible_name: 'Toggle local Qwen4 server',
        });
        this._button.connect('clicked', () => this._toggle());

        const quickSettings = Main.panel.statusArea.quickSettings;
        const conservation = quickSettings.menu._grid?.get_children().find(
            item => item.title === 'Conservation');
        if (conservation)
            quickSettings.menu.insertItemBefore(this._button, conservation, 1);
        else
            quickSettings.menu.addItem(this._button, 1);

        // Small top-bar indicator, matching the Conservation button.
        this._panelButton = new St.Button({
            style_class: 'panel-button',
            can_focus: true,
            track_hover: true,
        });
        this._label = new St.Label({y_align: Clutter.ActorAlign.CENTER});
        const box = new St.BoxLayout({style_class: 'panel-status-menu-box'});
        box.add_child(new St.Icon({
            icon_name: 'computer-symbolic',
            style_class: 'system-status-icon',
        }));
        box.add_child(this._label);
        this._panelButton.set_child(box);
        this._panelButton.connect('clicked', () => this._toggle());
        const center = Main.panel._centerBox;
        const clockIndex = center.get_children().indexOf(
            Main.panel.statusArea.dateMenu.container);
        center.insert_child_at_index(this._panelButton, clockIndex + 1);

        this._refresh();
        this._menu = quickSettings.menu;
        this._menuSignal = this._menu.connect('open-state-changed', (_m, isOpen) => {
            if (isOpen)
                this._refresh();
        });
        this._timer = GLib.timeout_add_seconds(GLib.PRIORITY_DEFAULT, 5, () => {
            this._refresh();
            return GLib.SOURCE_CONTINUE;
        });
    }

    _refresh() {
        let enabled = false;
        try {
            const [, contents] = this._file.load_contents(null);
            enabled = new TextDecoder().decode(contents).trim() === '1';
        } catch (error) {
            enabled = false;
        }
        this._button.checked = enabled;
        this._button.subtitle = this._busy ? 'Changing…' : enabled ? 'ON' : 'OFF';
        this._button.accessible_name = enabled
            ? 'Qwen 4 is on: local server is running. Click to turn it off.'
            : 'Qwen 4 is off. Click to start the local Qwen4 server.';
        this._button.reactive = !this._busy;
        this._label.text = `Q4 ${this._busy ? '…' : enabled ? 'ON' : 'OFF'}`;
        this._panelButton.accessible_name = this._button.accessible_name;
        this._panelButton.reactive = !this._busy;
    }

    _toggle() {
        if (this._busy)
            return;
        this._busy = true;
        this._refresh();
        try {
            const process = Gio.Subprocess.new(
                [TOGGLE], Gio.SubprocessFlags.NONE);
            process.wait_check_async(null, (source, result) => {
                try {
                    source.wait_check_finish(result);
                } catch (error) {
                    Main.notifyError('Qwen 4', error.message);
                } finally {
                    this._busy = false;
                    this._refresh();
                }
            });
        } catch (error) {
            this._busy = false;
            this._refresh();
            Main.notifyError('Qwen 4', error.message);
        }
    }

    disable() {
        if (this._menuSignal) {
            this._menu.disconnect(this._menuSignal);
            this._menuSignal = null;
        }
        this._menu = null;
        if (this._timer) {
            GLib.Source.remove(this._timer);
            this._timer = null;
        }
        this._button?.destroy();
        this._panelButton?.destroy();
        this._button = null;
        this._panelButton = null;
        this._label = null;
        this._file = null;
    }
}
