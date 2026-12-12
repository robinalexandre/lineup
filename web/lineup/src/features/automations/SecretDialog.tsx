/**
 * A webhook's secret, shown this once (docs/hub-api.md §34): the hub never sends it again, so the
 * sheet says so and offers Copy for it and for the address its sender calls.
 */

import { useToast } from '../../shared/toast';
import { Dialog } from '../../design/Dialog';
import { Icon } from '../../design/Icon';
import { automationsCopy as copy } from './copy';

export interface ShownSecret {
  secret: string;
  url: string | null;
}

export function SecretDialog({ shown, onClose }: { shown: ShownSecret; onClose: () => void }) {
  const words = copy.secret;
  const toast = useToast();

  const copyText = async (text: string) => {
    try {
      await navigator.clipboard.writeText(text);
      toast.show({ text: words.copied });
    } catch {
      toast.show({ text: words.copyFailed });
    }
  };

  return (
    <Dialog
      title={words.title}
      onClose={onClose}
      footer={
        <button type="button" className="button button--primary" onClick={onClose}>
          {words.done}
        </button>
      }
    >
      <div className="automation-secret">
        <p className="t-secondary">{words.intro}</p>
        <p className="t-headline automation-secret__once">
          <Icon name="warning" size={14} />
          {words.once}
        </p>
        {shown.url ? <Copyable kind="url" label={words.url} value={shown.url} onCopy={() => void copyText(shown.url!)} /> : null}
        <Copyable kind="secret" label={words.secret} value={shown.secret} onCopy={() => void copyText(shown.secret)} />
      </div>
    </Dialog>
  );
}

function Copyable({ kind, label, value, onCopy }: { kind: string; label: string; value: string; onCopy: () => void }) {
  return (
    <div className="field">
      <span className="field__label">{label}</span>
      <div className="automation-secret__value">
        <code className="t-mono" data-testid={`shown-${kind}`}>
          {value}
        </code>
        <button type="button" className="button" onClick={onCopy} aria-label={`${copy.secret.copy} · ${label}`}>
          <Icon name="copy" size={14} />
          {copy.secret.copy}
        </button>
      </div>
    </div>
  );
}
