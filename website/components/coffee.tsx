"use client";

import { useId, useRef, useState } from "react";

export function Coffee({ upiId }: { upiId: string }) {
  const dialog = useRef<HTMLDialogElement>(null);
  const field = useRef<HTMLInputElement>(null);
  const title = useId();
  const [status, setStatus] = useState("");

  async function copyId() {
    try {
      await navigator.clipboard.writeText(upiId);
      setStatus("UPI ID copied.");
    } catch {
      field.current?.focus();
      field.current?.select();
      setStatus("Select and copy the UPI ID manually.");
    }
  }

  return (
    <>
      <button type="button" className="pulse-coffee-trigger" onClick={() => { setStatus(""); dialog.current?.showModal(); }}>
        <svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.7" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
          <path d="M3.5 8.5h13v5a5 5 0 0 1-5 5h-3a5 5 0 0 1-5-5zM16.5 9.5h2a2.5 2.5 0 0 1 0 5h-2M3 21h17M8 3v2.5m4-2.5v2.5" />
        </svg>
        Buy Me a Coffee
      </button>
      <dialog className="pulse-coffee-dialog" aria-labelledby={title} ref={dialog}>
        <form method="dialog">
          <button className="pulse-coffee-close" type="submit" aria-label="Close">×</button>
        </form>
        <h2 id={title}>Buy Me a Coffee</h2>
        <p>PULSE is free. To support it, scan the QR or copy the ID into your UPI app.</p>
        <img className="pulse-coffee-qr" src="/media/pulse-support-upi.png" width="1440" height="2000" loading="lazy" alt="Google Pay UPI QR for supporting PULSE" />
        <label htmlFor={title + "-upi"}>UPI ID</label>
        <div className="pulse-coffee-copy">
          <input id={title + "-upi"} ref={field} value={upiId} readOnly spellCheck={false} />
          <button type="button" onClick={copyId}>Copy ID</button>
        </div>
        <p className="pulse-coffee-status" role="status">{status}</p>
      </dialog>
    </>
  );
}
