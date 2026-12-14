/**
 * UI kit component for React projects: renders the kit's markup (styles/kit/kit.css), needs only React.
 */
import { useEffect, useId, useLayoutEffect, useRef, useState } from "react";

// A tip opens after the pointer rests on it a moment, at once on focus, and at once next to a tip that just closed.
const DELAY = 500;
const WARM = 600;
let warmUntil = 0;

/** Whether the tip is shown: show at once, rest (after the pointer rests a moment, at once while warm) and hide.
 *  onHide runs on every hide. A hide of a shown tip warms the next one. */
function useTimedShow(onHide: () => void) {
  const [shown, setShown] = useState(false);
  const wait = useRef<number | null>(null);
  const cancel = () => {
    if (wait.current !== null) window.clearTimeout(wait.current);
    wait.current = null;
  };
  const show = () => {
    cancel();
    setShown(true);
  };
  const hide = () => {
    cancel();
    onHide();
    setShown((s) => {
      if (s) warmUntil = Date.now() + WARM;
      return false;
    });
  };
  const rest = () => {
    if (shown || wait.current !== null) return;
    if (Date.now() < warmUntil) show();
    else wait.current = window.setTimeout(show, DELAY);
  };
  useEffect(() => cancel, []);
  return { shown, show, hide, rest };
}

/** The bubble's place: to the left or right edge when it would run off, below its button when there is no room above. */
function placeClass(r: DOMRect, width: number) {
  return (r.left < 8 ? " is-left" : r.right > width - 8 ? " is-right" : "") + (r.top < 8 ? " is-below" : "");
}

/** Keeps a shown bubble on the screen (see placeClass). */
function usePlacement(shown: boolean, bubble: React.RefObject<HTMLSpanElement | null>, setPlace: (place: string) => void) {
  useLayoutEffect(() => {
    if (!shown || !bubble.current) return;
    setPlace(placeClass(bubble.current.getBoundingClientRect(), window.innerWidth));
  }, [shown]);
}

/** Closes a shown tip on scroll, wheel or a press elsewhere. */
function useCloseAway(shown: boolean, button: React.RefObject<HTMLButtonElement | null>, hide: () => void) {
  useEffect(() => {
    if (!shown) return;
    const away = (e: Event) => {
      if (e.type === "pointerdown" && button.current?.contains(e.target as Node)) return;
      hide();
    };
    window.addEventListener("scroll", away, true);
    window.addEventListener("wheel", away, { passive: true });
    document.addEventListener("pointerdown", away, true);
    return () => {
      window.removeEventListener("scroll", away, true);
      window.removeEventListener("wheel", away);
      document.removeEventListener("pointerdown", away, true);
    };
  }, [shown]);
}

/** An info tip next to a figure or column name: the question as its label, the answer on hover and focus. */
export function Tip({ label, text }: { label: string; text: string }) {
  const [place, setPlace] = useState("");
  const id = useId();
  const button = useRef<HTMLButtonElement>(null);
  const bubble = useRef<HTMLSpanElement>(null);
  const { shown, show, hide, rest } = useTimedShow(() => setPlace(""));
  usePlacement(shown, bubble, setPlace);
  useCloseAway(shown, button, hide);
  return (
    <button
      aria-describedby={id}
      aria-label={label}
      className="kit-tip"
      onBlur={hide}
      onClick={(e) => {
        e.preventDefault();
        if (shown) hide();
        else show();
      }}
      onFocus={show}
      onKeyDown={(e) => {
        if (e.key === "Escape" && shown) {
          e.preventDefault(); // the tip only: a dialog or side panel around it stays open
          e.stopPropagation();
          hide();
        }
      }}
      onMouseEnter={rest}
      onMouseLeave={(e) => {
        if (document.activeElement !== e.currentTarget) hide();
      }}
      ref={button}
      type="button"
    >
      <span className={"kit-tip__bubble" + (shown ? place : "")} hidden={!shown} id={id} ref={bubble} role="tooltip">
        {text}
      </span>
    </button>
  );
}
