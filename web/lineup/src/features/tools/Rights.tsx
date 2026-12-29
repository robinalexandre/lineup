/** What a tool is given, by a token or a sign-in alike: a name, rights (none ticked at first), an end. */

import { useId } from 'react';
import { isHubError } from '../../api/errors';
import type { ConnectedTools, ToolScope } from '../../api/mcp';
import { FormSection, SwitchRow, assistantErrorText } from '../settings/AssistantParts';
import { toolsCopy as copy } from './copy';
import { signInCopy } from './signInCopy';

const DAYS = [7, 30, 90, 180, 365];

export function problemText(error: unknown): string {
  const code = isHubError(error) ? error.body?.code : undefined;
  if (typeof code === 'string' && copy.trust[code]) return copy.trust[code];
  if (code === 'too_many') return copy.add.tooMany;
  if (code === 'merged') return signInCopy.notes.merged;
  if (code === 'answered' || code === 'expired') return copy.requests.over;
  if (code === 'canceled' || code === 'not_available') return copy.requests.gone;
  return assistantErrorText(error, copy.off);
}

export function Rights({
  tools,
  name,
  onName,
  scopes,
  onScopes,
  days,
  onDays,
}: {
  tools: ConnectedTools;
  name: string;
  onName: (name: string) => void;
  scopes: ReadonlySet<ToolScope>;
  onScopes: (scopes: Set<ToolScope>) => void;
  days: number;
  onDays: (days: number) => void;
}) {
  const id = useId();
  const toggle = (scope: ToolScope, on: boolean) => {
    const next = new Set(scopes);
    if (on) next.add(scope);
    else next.delete(scope);
    onScopes(next);
  };
  const rows = (writes: boolean) =>
    tools.scopes
      .filter((scope) => scope.writes === writes)
      .map((scope) =>
        scope.available ? (
          <SwitchRow
            key={scope.name}
            label={copy.scope[scope.name] ?? scope.name}
            checked={scopes.has(scope.name)}
            onChange={(on) => toggle(scope.name, on)}
          />
        ) : (
          <div key={scope.name} className="form-row t-secondary">
            <span>{copy.scope[scope.name] ?? scope.name}</span>
            <span>{copy.add.unavailable}</span>
          </div>
        ),
      );
  return (
    <>
      <FormSection>
        <div className="form-row">
          <label htmlFor={`${id}-name`}>{copy.add.name}</label>
          <input
            id={`${id}-name`}
            value={name}
            maxLength={60}
            placeholder={copy.add.namePlaceholder}
            autoComplete="off"
            onChange={(event) => onName(event.target.value)}
          />
        </div>
      </FormSection>
      <FormSection title={copy.add.reads} footer={copy.add.privacy}>
        {rows(false)}
      </FormSection>
      <FormSection title={copy.add.writes} footer={copy.add.writesHelp}>
        {rows(true)}
      </FormSection>
      <FormSection>
        <div className="form-row">
          <label htmlFor={`${id}-days`}>{copy.add.expiry}</label>
          <select id={`${id}-days`} className="assistant__select" value={days} onChange={(event) => onDays(Number(event.target.value))}>
            {[...new Set([...DAYS, tools.days.default])]
              .filter((n) => n <= tools.days.max)
              .sort((a, b) => a - b)
              .map((n) => (
                <option key={n} value={n}>
                  {copy.add.days(n)}
                </option>
              ))}
          </select>
        </div>
      </FormSection>
    </>
  );
}
