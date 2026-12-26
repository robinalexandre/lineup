/**
 * The sheet that adds a model (docs/hub-api.md §36): a provider, how it answers (its API, a
 * Claude, ChatGPT or GitHub Copilot plan), the model's name, and a key, a plan's token or a
 * local server's address. Test asks the model one short question before anything is kept. A key or
 * a token goes to the hub in the request body and is forgotten here once the model is added.
 */

import { useId, useRef, useState } from 'react';
import { isHubError } from '../../api/errors';
import { hub } from '../../api/hub';
import { newIdempotencyKey } from '../../api/client';
import { addModel, signInAccount, testNewModel, type Engine, type Model, type ModelProvider, type NewModel } from '../../api/models';
import { Dialog, FieldProblem } from '../../design/Dialog';
import { PendingButton } from '../../design/PendingButton';
import { commonCopy } from '../../shared/copy';
import { FormSection } from '../settings/AssistantParts';
import { modelsCopy as copy } from './copy';
import { modelsErrorText, testText } from './errors';
import { engineName } from './names';

type Problems = Partial<Record<'model' | 'api_key' | 'token' | 'base_url' | 'form', string>>;

export function AddModelDialog({
  providers,
  onClose,
  onAdded,
}: {
  providers: ModelProvider[];
  onClose: () => void;
  onAdded: (model: Model) => void;
}) {
  const formId = useId();
  const providerId = useId();
  const engineId = useId();
  const [provider, setProvider] = useState<ModelProvider | null>(providers[0] ?? null);
  const [engine, setEngine] = useState<Engine>(providers[0]?.engines[0] ?? 'api');
  const [model, setModel] = useState('');
  const [apiKey, setApiKey] = useState('');
  const [token, setToken] = useState('');
  const [url, setUrl] = useState('');
  const [label, setLabel] = useState('');
  const [busy, setBusy] = useState<'test' | 'save' | null>(null);
  const [problems, setProblems] = useState<Problems>({});
  const [tested, setTested] = useState<{ ok: boolean; text: string } | null>(null);
  // One key per attempt the user did not change: a retry after a lost answer is not a second model.
  const key = useRef(newIdempotencyKey());

  const plan = engine !== 'api';
  const keyNeeded = engine === 'api' && provider?.needs_key === true;
  const account = signInAccount(engine);
  // GitHub Copilot has no API: no key could take over from the plan.
  const keyTaken = engine !== 'copilot-subscription';
  const modelNeeded = !!provider?.model_required && !(account && !apiKey.trim());

  const changed = () => {
    key.current = newIdempotencyKey();
    setTested(null);
  };

  const choose = (id: string) => {
    const next = providers.find((entry) => entry.id === id) ?? null;
    setProvider(next);
    setEngine(next?.engines[0] ?? 'api');
    setUrl('');
    setProblems({});
    changed();
  };

  const check = (): Problems => {
    const found: Problems = {};
    if (modelNeeded && !model.trim()) found.model = copy.sheet.needModel;
    if (keyNeeded && !apiKey.trim()) found.api_key = copy.sheet.needKey;
    if (engine === 'subscription' && !token.trim()) found.token = copy.sheet.needToken;
    if (provider?.local && !url.trim()) found.base_url = copy.sheet.needUrl;
    return found;
  };

  const body = (): NewModel | null => {
    if (!provider) return null;
    const out: NewModel = { provider: provider.id, engine };
    if (model.trim()) out.model = model.trim();
    if (label.trim()) out.label = label.trim();
    if (keyTaken && apiKey.trim()) out.api_key = apiKey.trim();
    if (engine === 'subscription' && token.trim()) out.token = token.trim();
    if (provider.local && url.trim()) out.base_url = url.trim();
    return out;
  };

  const fieldProblem = (error: unknown): Problems => {
    const text = modelsErrorText(error);
    if (isHubError(error, 'invalid') && error.field && ['model', 'api_key', 'token', 'base_url'].includes(error.field)) {
      return { [error.field]: text };
    }
    return { form: text };
  };

  const test = async () => {
    if (busy) return;
    const found = check();
    setProblems(found);
    const sent = body();
    if (Object.keys(found).length > 0 || !sent) return;
    setBusy('test');
    setTested(null);
    try {
      const result = await testNewModel(hub, sent);
      setTested({ ok: result.ok, text: testText(result) });
    } catch (error) {
      setProblems(fieldProblem(error));
    } finally {
      setBusy(null);
    }
  };

  const save = async () => {
    if (busy) return;
    const found = check();
    setProblems(found);
    const sent = body();
    if (Object.keys(found).length > 0 || !sent) return;
    setBusy('save');
    try {
      const added = await addModel(hub, sent, key.current);
      // The secrets leave this sheet now: kept on the hub only.
      setApiKey('');
      setToken('');
      onAdded(added);
    } catch (error) {
      key.current = newIdempotencyKey();
      setProblems(fieldProblem(error));
    } finally {
      setBusy(null);
    }
  };

  const defaultModel = provider?.default_model;
  const modelFooter = defaultModel
    ? copy.sheet.modelDefault(defaultModel)
    : account
      ? copy.sheet.modelPlanDefault
      : undefined;

  return (
    <Dialog
      title={copy.sheet.title}
      onClose={onClose}
      footer={
        <>
          <button type="button" className="button" onClick={onClose}>
            {commonCopy.cancel}
          </button>
          <PendingButton onClick={() => void test()} pending={busy === 'test'} expecting="seconds" disabled={busy === 'save' || !provider}>
            {busy === 'test' ? copy.sheet.testing : copy.sheet.test}
          </PendingButton>
          <PendingButton type="submit" form={formId} className="button--primary" pending={busy === 'save'} expecting="seconds" disabled={busy === 'test' || !provider}>
            {busy === 'save' ? copy.sheet.saving : copy.sheet.save}
          </PendingButton>
        </>
      }
    >
      <form
        id={formId}
        className="dialog-form"
        autoComplete="off"
        onSubmit={(event) => {
          event.preventDefault();
          void save();
        }}
      >
        <FormSection>
          <div className="form-row">
            <label htmlFor={providerId}>{copy.sheet.provider}</label>
            <select id={providerId} className="assistant__select" value={provider?.id ?? ''} onChange={(event) => choose(event.target.value)}>
              {providers.map((entry) => (
                <option key={entry.id} value={entry.id}>
                  {entry.name}
                </option>
              ))}
            </select>
          </div>
          {provider && provider.engines.length > 1 ? (
            <div className="form-row">
              <label htmlFor={engineId}>{copy.sheet.engine}</label>
              <select
                id={engineId}
                className="assistant__select"
                value={engine}
                onChange={(event) => {
                  setEngine(event.target.value as Engine);
                  setProblems({});
                  changed();
                }}
              >
                {provider.engines.map((entry) => (
                  <option key={entry} value={entry}>
                    {engineName(entry)}
                  </option>
                ))}
              </select>
            </div>
          ) : null}
        </FormSection>
        <div className="t-footnote t-secondary">
          <p>{copy.sheet.geminiNote}</p>
          <p>{copy.sheet.cursorNote}</p>
        </div>
        <FormSection footer={modelFooter}>
          <Field
            label={copy.sheet.model}
            value={model}
            placeholder={defaultModel ?? copy.sheet.modelPlaceholder}
            onChange={(value) => {
              setModel(value);
              changed();
            }}
          />
          <FieldProblem text={problems.model} />
          <Field label={copy.sheet.label} value={label} onChange={setLabel} />
        </FormSection>
        {provider?.local ? (
          <FormSection footer={copy.sheet.urlFooter}>
            <Field
              label={copy.sheet.url}
              value={url}
              type="url"
              placeholder="http://192.168.1.50:11434/v1"
              onChange={(value) => {
                setUrl(value);
                changed();
              }}
            />
            <FieldProblem text={problems.base_url} />
          </FormSection>
        ) : null}
        {engine === 'subscription' ? (
          <FormSection footer={copy.sheet.tokenFooter}>
            <Field
              label={copy.sheet.token}
              value={token}
              type="password"
              onChange={(value) => {
                setToken(value);
                changed();
              }}
            />
            <FieldProblem text={problems.token} />
          </FormSection>
        ) : null}
        {account ? <p className="t-footnote t-secondary">{copy.sheet.signInFooter(account)}</p> : null}
        {engine === 'copilot-subscription' ? (
          <p className="t-footnote t-secondary">
            {copy.sheet.copilotNote}{' '}
            <a href="https://github.com/settings/copilot" target="_blank" rel="noreferrer noopener">
              {copy.sheet.copilotSettings}
            </a>
          </p>
        ) : null}
        {provider?.id === 'opencode' ? <p className="t-footnote t-secondary">{copy.sheet.openCodeNote}</p> : null}
        {keyTaken ? (
          <FormSection footer={plan ? copy.sheet.fallbackFooter : copy.sheet.keyFooter}>
            <Field
              label={plan ? copy.sheet.apiKeyFallback : keyNeeded ? copy.sheet.apiKey : copy.sheet.apiKeyOptional}
              value={apiKey}
              type="password"
              onChange={(value) => {
                setApiKey(value);
                changed();
              }}
            />
            <FieldProblem text={problems.api_key} />
          </FormSection>
        ) : null}
        {tested ? (
          <p className={`t-footnote models__test${tested.ok ? '' : ' models__test--failed'}`} role="status">
            {tested.text}
          </p>
        ) : null}
        <FieldProblem text={problems.form} />
      </form>
    </Dialog>
  );
}

function Field({
  label,
  value,
  onChange,
  type = 'text',
  placeholder,
}: {
  label: string;
  value: string;
  onChange: (value: string) => void;
  type?: 'text' | 'password' | 'url';
  placeholder?: string;
}) {
  const id = useId();
  return (
    <div className="form-field">
      <label className="t-footnote t-secondary" htmlFor={id}>
        {label}
      </label>
      <input
        id={id}
        className="form-input"
        type={type}
        value={value}
        placeholder={placeholder}
        autoComplete={type === 'password' ? 'new-password' : 'off'}
        spellCheck={false}
        autoCapitalize="off"
        onChange={(event) => onChange(event.target.value)}
      />
    </div>
  );
}
