import { useEffect, useRef, type ReactNode } from "react";
import { Icon } from "./icons";

export function Group({ title, children }: { title: string; children: ReactNode }) {
  return <section>{title && <h2 className="group-heading">{title}</h2>}<div className="group">{children}</div></section>;
}

export function Modal({ title, onClose, children }: { title: string; onClose: () => void; children: ReactNode }) {
  const ref = useRef<HTMLDialogElement>(null);
  useEffect(() => {
    const dialog = ref.current;
    dialog?.showModal();
    return () => { dialog?.close(); };
  }, []);
  return <dialog className="sheet" ref={ref} aria-label={title} onCancel={event => { event.preventDefault(); onClose(); }}>
    <header className="sheet-header"><h2>{title}</h2><button className="round-button" aria-label="Close" onClick={onClose}><Icon name="close" /></button></header>
    {children}
  </dialog>;
}
