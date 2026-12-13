/**
 * Réglages › Modèles (docs/hub-api.md §36): the models that may answer, the server's own
 * first and shown like the others; the one that answers picked here, tested, signed in
 * (ChatGPT's code), removed (the server's own turned off and on, its settings being the
 * server's); the model of the background work when the server has roles; and a sheet to add one. Names, providers and addresses come from the hub as text: React renders
 * them, never as markup.
 */

import { useQuery, useQueryClient } from '@tanstack/react-query';
import { useId, useState } from 'react';
import {
  modelsQuery,
  pickModel,
  removeModel,
  setBackgroundModel,
  testModel,
  turnServerModel,
  type Model,
  type Models,
} from '../../api/models';
import { hub } from '../../api/hub';
import { ConfirmDialog } from '../../design/Dialog';
import { commonCopy } from '../../shared/copy';
import { useToast } from '../../shared/toast';
import { AssistantPage, AssistantProblem } from '../settings/AssistantParts';
import { AddModelDialog } from './AddModelDialog';
import { SignInDialog } from './SignInDialog';
import { modelsCopy as copy } from './copy';
import { modelsErrorText, testText } from './errors';
import { modelLine } from './names';
import './models.css';

export function ModelsScreen() {
  const queryClient = useQueryClient();
  const toast = useToast();
  const list = useQuery(modelsQuery(hub));
  const [adding, setAdding] = useState(false);
  const [removing, setRemoving] = useState<Model | null>(null);
  const [signingIn, setSigningIn] = useState<Model | null>(null);
  const [busy, setBusy] = useState<string | null>(null);
  const [tests, setTests] = useState<Record<string, { ok: boolean; text: string }>>({});

  const failed = (error: unknown) => toast.show({ text: modelsErrorText(error) });
  const store = (next: Models) => queryClient.setQueryData(modelsQuery(hub).queryKey, next);

  const pick = async (model: Model) => {
    setBusy(model.id);
    try {
      store(await pickModel(hub, model.id));
      toast.show({ text: copy.picked(model.label) });
    } catch (error) {
      failed(error);
    } finally {
      setBusy(null);
    }
  };

  const test = async (model: Model) => {
    setBusy(model.id);
    try {
      const result = await testModel(hub, model.id);
      setTests((current) => ({ ...current, [model.id]: { ok: result.ok, text: testText(result) } }));
    } catch (error) {
      failed(error);
    } finally {
      setBusy(null);
    }
  };

  const turn = async (model: Model, on: boolean) => {
    setBusy(model.id);
    try {
      store(await turnServerModel(hub, on));
      toast.show({ text: on ? copy.turnedOn(model.label) : copy.turnedOff(model.label) });
    } catch (error) {
      failed(error);
    } finally {
      setBusy(null);
    }
  };

  const background = async (id: string | null) => {
    setBusy('background');
    try {
      const next = await setBackgroundModel(hub, id);
      store(next);
      const model = next.models.find((m) => m.id === id);
      toast.show({ text: model ? copy.background.changed(model.label) : copy.background.followsChat });
    } catch (error) {
      failed(error);
    } finally {
      setBusy(null);
    }
  };

  const remove = async (model: Model) => {
    try {
      await removeModel(hub, model.id);
      toast.show({ text: copy.removed });
    } catch (error) {
      failed(error);
    }
    await queryClient.invalidateQueries({ queryKey: modelsQuery(hub).queryKey });
  };

  const models = list.data?.models ?? [];

  return (
    <AssistantPage title={copy.title}>
      <p className="t-secondary">{copy.intro}</p>
      {list.error ? <AssistantProblem text={modelsErrorText(list.error)} onRetry={() => void list.refetch()} /> : null}
      {!list.error && list.isPending ? <p className="t-secondary">{copy.loading}</p> : null}
      {models.map((model) => (
        <ModelCard
          key={model.id}
          model={model}
          busy={busy === model.id}
          test={tests[model.id]}
          onPick={() => void pick(model)}
          onTest={() => void test(model)}
          onSignIn={() => setSigningIn(model)}
          onRemove={() => setRemoving(model)}
          onTurn={(on) => void turn(model, on)}
        />
      ))}
      {list.data?.roles ? (
        <BackgroundPicker
          data={list.data}
          busy={busy === 'background'}
          onChange={(id) => void background(id)}
        />
      ) : null}
      {list.data ? (
        <button type="button" className="button button--primary models__add" onClick={() => setAdding(true)}>
          {copy.add}
        </button>
      ) : null}
      {adding && list.data ? (
        <AddModelDialog
          providers={list.data.providers}
          onClose={() => setAdding(false)}
          onAdded={(model) => {
            setAdding(false);
            toast.show({ text: copy.added });
            void queryClient.invalidateQueries({ queryKey: modelsQuery(hub).queryKey });
            if (model.engine === 'chatgpt-subscription' && model.signed_in === false) setSigningIn(model);
          }}
        />
      ) : null}
      {signingIn ? (
        <SignInDialog
          model={signingIn}
          onClose={() => {
            setSigningIn(null);
            void queryClient.invalidateQueries({ queryKey: modelsQuery(hub).queryKey });
          }}
        />
      ) : null}
      {removing ? (
        <ConfirmDialog
          title={copy.removeTitle(removing.label)}
          message={copy.removeMessage}
          confirm={copy.remove}
          cancel={commonCopy.cancel}
          onCancel={() => setRemoving(null)}
          onConfirm={() => {
            const model = removing;
            setRemoving(null);
            void remove(model);
          }}
        />
      ) : null}
    </AssistantPage>
  );
}

/** Who does the background work: "Same as chat" (the default), or any model of the list that is on. */
function BackgroundPicker({ data, busy, onChange }: { data: Models; busy: boolean; onChange: (id: string | null) => void }) {
  const id = useId();
  const choices = data.models.filter((model) => !model.off);
  const value = data.roles?.background ?? '';
  return (
    <section className="models__roles" aria-labelledby={`${id}-title`} data-testid="models-background">
      <h2 id={`${id}-title`} className="t-headline">
        {copy.background.title}
      </h2>
      <div className="form-row">
        <label htmlFor={id}>{copy.background.label}</label>
        <select
          id={id}
          className="assistant__select"
          value={choices.some((model) => model.id === value) ? value : ''}
          disabled={busy}
          onChange={(event) => onChange(event.target.value || null)}
        >
          <option value="">{copy.background.same}</option>
          {choices.map((model) => (
            <option key={model.id} value={model.id}>
              {model.label}
            </option>
          ))}
        </select>
      </div>
      <p className="t-footnote t-secondary">{copy.background.footer}</p>
    </section>
  );
}

function ModelCard({
  model,
  busy,
  test,
  onPick,
  onTest,
  onSignIn,
  onRemove,
  onTurn,
}: {
  model: Model;
  busy: boolean;
  test: { ok: boolean; text: string } | undefined;
  onPick: () => void;
  onTest: () => void;
  onSignIn: () => void;
  onRemove: () => void;
  onTurn: (on: boolean) => void;
}) {
  const needsSignIn = model.engine === 'chatgpt-subscription' && model.signed_in === false;
  const server = model.source === 'server';
  return (
    <section className="models__model" aria-label={model.label} data-testid={`model-${model.id}`}>
      <div className="models__head">
        <div className="assistant-row__text">
          <p className="t-headline">{model.label}</p>
          <p className="t-subheadline t-secondary">{modelLine(model)}</p>
          {model.base_url ? <p className="t-footnote t-secondary models__url">{model.base_url}</p> : null}
        </div>
        <span className="models__chips">
          {model.active ? <span className="chip models__chip models__chip--active">{copy.answering}</span> : null}
          {model.off ? <span className="chip models__chip">{copy.offChip}</span> : null}
          {needsSignIn ? <span className="chip models__chip models__chip--attention">{copy.notSignedIn}</span> : null}
        </span>
      </div>
      {server ? <p className="t-footnote t-secondary">{copy.serverSettings}</p> : null}
      {model.has_api_key && !server ? <p className="t-footnote t-secondary">{copy.keyKept}</p> : null}
      {test ? (
        <p className={`t-footnote models__test${test.ok ? '' : ' models__test--failed'}`} role="status">
          {test.text}
        </p>
      ) : null}
      <div className="assistant-row__actions models__actions" role="group" aria-label={copy.actions(model.label)}>
        {!model.active && !model.off ? (
          <button type="button" className="button button--primary" onClick={onPick} disabled={busy}>
            {copy.use}
          </button>
        ) : null}
        {model.off ? (
          <button type="button" className="button button--primary" onClick={() => onTurn(true)} disabled={busy}>
            {copy.turnOn}
          </button>
        ) : null}
        {needsSignIn ? (
          <button type="button" className="button" onClick={onSignIn} disabled={busy}>
            {copy.signIn}
          </button>
        ) : null}
        <button type="button" className="button" onClick={onTest} disabled={busy}>
          {busy ? copy.testing : copy.test}
        </button>
        {server && !model.off ? (
          <button type="button" className="button button--plain" onClick={() => onTurn(false)} disabled={busy}>
            {copy.turnOff}
          </button>
        ) : null}
        {model.removable && !server ? (
          <button type="button" className="button button--plain assistant-row__destructive" onClick={onRemove}>
            {copy.remove}
          </button>
        ) : null}
      </div>
    </section>
  );
}
