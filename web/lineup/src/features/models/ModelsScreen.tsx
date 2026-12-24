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
import { PendingButton } from '../../design/PendingButton';
import { commonCopy } from '../../shared/copy';
import { useToast } from '../../shared/toast';
import { AssistantPage, AssistantProblem } from '../settings/AssistantParts';
import { AddModelDialog } from './AddModelDialog';
import { SignInDialog } from './SignInDialog';
import { modelsCopy as copy } from './copy';
import { modelsErrorText, testText } from './errors';
import { modelLine } from './names';
import './models.css';

type ModelAction = 'pick' | 'test' | 'turnOn' | 'turnOff' | 'remove' | 'background';

export function ModelsScreen() {
  const queryClient = useQueryClient();
  const toast = useToast();
  const list = useQuery(modelsQuery(hub));
  const [adding, setAdding] = useState(false);
  const [removing, setRemoving] = useState<Model | null>(null);
  const [signingIn, setSigningIn] = useState<Model | null>(null);
  const [busy, setBusy] = useState<{ id: string; action: ModelAction } | null>(null);
  const [tests, setTests] = useState<Record<string, { ok: boolean; text: string }>>({});

  const failed = (error: unknown) => toast.show({ text: modelsErrorText(error) });
  const store = (next: Models) => queryClient.setQueryData(modelsQuery(hub).queryKey, next);

  const pick = async (model: Model) => {
    setBusy({ id: model.id, action: 'pick' });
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
    setBusy({ id: model.id, action: 'test' });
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
    setBusy({ id: model.id, action: on ? 'turnOn' : 'turnOff' });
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
    setBusy({ id: 'background', action: 'background' });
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
    setBusy({ id: model.id, action: 'remove' });
    try {
      await removeModel(hub, model.id);
      toast.show({ text: copy.removed });
    } catch (error) {
      failed(error);
    }
    await queryClient.invalidateQueries({ queryKey: modelsQuery(hub).queryKey });
    setBusy(null);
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
          busy={busy?.id === model.id}
          action={busy?.id === model.id ? busy.action : null}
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
          busy={busy?.action === 'background'}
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
  action,
  test,
  onPick,
  onTest,
  onSignIn,
  onRemove,
  onTurn,
}: {
  model: Model;
  busy: boolean;
  action: ModelAction | null;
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
          <PendingButton className="button--primary" onClick={onPick} pending={action === 'pick'} disabled={busy && action !== 'pick'}>
            {copy.use}
          </PendingButton>
        ) : null}
        {model.off ? (
          <PendingButton className="button--primary" onClick={() => onTurn(true)} pending={action === 'turnOn'} disabled={busy && action !== 'turnOn'}>
            {copy.turnOn}
          </PendingButton>
        ) : null}
        {needsSignIn ? (
          <button type="button" className="button" onClick={onSignIn} disabled={busy}>
            {copy.signIn}
          </button>
        ) : null}
        <PendingButton onClick={onTest} pending={action === 'test'} expecting="seconds" disabled={busy && action !== 'test'}>
          {action === 'test' ? copy.testing : copy.test}
        </PendingButton>
        {server && !model.off ? (
          <PendingButton className="button--plain" onClick={() => onTurn(false)} pending={action === 'turnOff'} disabled={busy && action !== 'turnOff'}>
            {copy.turnOff}
          </PendingButton>
        ) : null}
        {model.removable && !server ? (
          <PendingButton className="button--plain assistant-row__destructive" onClick={onRemove} pending={action === 'remove'} disabled={busy && action !== 'remove'}>
            {copy.remove}
          </PendingButton>
        ) : null}
      </div>
    </section>
  );
}
