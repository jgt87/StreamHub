/**
 * UI kit component for React projects: renders the kit's markup (styles/kit/kit.css), needs only React.
 * Adapted from an open-source component library (MIT licence; see ../LICENSE-kokonutui.txt).
 */
import { useId } from "react";

/** A control of its own inside the row keeps its click; anything else in the row flips the switch. */
const ROW_SKIP = 'button, a, input, select, textarea, label, [role="switch"], [tabindex]';

/**
 * An on/off switch with its label: a row with the label text and a <button role="switch" aria-checked>
 * named by that text. The drawn row is the target: a click anywhere on it flips the switch, as a check
 * box's label does, while the switch itself stays drawn 36×20; the keyboard reaches the switch itself.
 * disabled keeps it focusable (aria-disabled): it looks unavailable and a click, Space or Enter leaves it
 * as it is; busy (aria-busy, and aria-disabled while it lasts) does the same while it saves.
 */
export function Switch({ checked, onChange, label, disabled, busy }: { checked: boolean; onChange: (checked: boolean) => void; label: string; disabled?: boolean; busy?: boolean }) {
  const id = useId();
  const off = !!disabled || !!busy;
  const flip = () => {
    if (!off) onChange(!checked);
  };
  return (
    <div
      /* design: the row is the hit area of its switch <button>, as a check box's label is; keys reach the button */
      className="kit-switch-row"
      onClick={(e) => {
        if (!(e.target as Element).closest(ROW_SKIP)) flip();
      }}
    >
      <span className="kit-switch-row__text" id={id}>
        {label}
      </span>
      <button aria-busy={busy || undefined} aria-checked={checked} aria-disabled={off || undefined} aria-labelledby={id} className="kit-switch" onClick={flip} role="switch" type="button" />
    </div>
  );
}
