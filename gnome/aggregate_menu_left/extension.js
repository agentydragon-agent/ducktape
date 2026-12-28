import { Extension } from "resource:///org/gnome/shell/extensions/extension.js";
import * as Main from "resource:///org/gnome/shell/ui/main.js";

// Moves only the aggregate (quick settings) menu from the right panel box
// to the left panel box, after the Activities button. Everything else stays
// where GNOME Shell puts it. Follows the reparenting pattern Just Perfection
// uses for the clock: re-apply on child-added so the move survives Shell
// re-adding the indicator, and restore the original parent/index on disable.
export default class AggregateMenuLeftExtension extends Extension {
  enable() {
    if (this._enabled) return;
    const quickSettings = Main.panel.statusArea.quickSettings;
    if (!quickSettings?.container) {
      logError("aggregate-menu-left: no quickSettings indicator; not moving anything");
      return;
    }
    const container = quickSettings.container;
    const parent = container.get_parent();
    if (!parent) {
      logError("aggregate-menu-left: quickSettings container has no parent; not moving anything");
      return;
    }
    this._container = container;
    this._originalParent = parent;
    this._originalIndex = parent.get_child_index(container);
    this._enabled = true;

    this._signals = [];
    for (const box of [Main.panel._leftBox, Main.panel._rightBox, Main.panel._centerBox]) {
      if (box) this._connectBox(box);
    }
    this._apply();
  }

  disable() {
    if (!this._enabled) return;
    for (const [box, id] of this._signals ?? []) {
      try {
        box.disconnect(id);
      } catch {
        // Box or signal already gone; restoring below is what matters.
      }
    }
    this._signals = null;

    const container = this._container;
    const parent = this._originalParent;
    if (container && parent && container.get_parent() !== parent) {
      if (container.get_parent()) container.get_parent().remove_child(container);
      const index = Math.min(this._originalIndex, parent.get_n_children());
      parent.insert_child_at_index(container, index);
    }
    this._container = null;
    this._originalParent = null;
    this._originalIndex = -1;
    this._enabled = false;
  }

  _connectBox(box) {
    try {
      this._signals.push([box, box.connect("child-added", () => this._apply())]);
    } catch {
      // Older Clutter versions expose this as actor-added instead.
      this._signals.push([box, box.connect("actor-added", () => this._apply())]);
    }
  }

  _apply() {
    const container = this._container;
    if (!container || !this._enabled) return;
    const leftBox = Main.panel._leftBox;
    if (!leftBox) return;
    const activities = Main.panel.statusArea.activities?.container;
    if (container.get_parent() === leftBox && activities) {
      const target = leftBox.get_child_index(activities) + 1;
      if (leftBox.get_child_index(container) === target) return;
    }
    if (container.get_parent()) container.get_parent().remove_child(container);
    let index = leftBox.get_n_children();
    if (activities && activities.get_parent() === leftBox) {
      index = leftBox.get_child_index(activities) + 1;
    }
    leftBox.insert_child_at_index(container, Math.min(index, leftBox.get_n_children()));
  }
}
