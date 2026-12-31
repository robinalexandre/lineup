/**
 * The assistant's name, character and face (docs/hub-api.md §44), opened from its card. The
 * name and the character are saved together; a picture imported or generated is a version,
 * shown as a preview, and only "Use as the face" changes the face. Generating is billed by
 * the image provider: it leaves on the button's press only, and the screen says so. So are
 * the expressions of a version, one picture each, made one after the other on one press.
 */

import { useQuery, useQueryClient } from '@tanstack/react-query';
import { useId, useRef, useState, type ChangeEvent, type FormEvent } from 'react';
import { Link } from 'react-router';
import { isHubError } from '../../api/errors';
import { hub } from '../../api/hub';
import {
  chooseFace,
  dropExpressions,
  forgetExpression,
  dropFaceVersion,
  generateFace,
  identityKey,
  identityQuery,
  importFace,
  makeExpression,
  setAutoExpressions,
  putIdentity,
  type FaceVersion,
  type Identity,
} from '../../api/identity';
import { paths } from '../../app/links';
import { Icon } from '../../design/Icon';
import { PendingButton } from '../../design/PendingButton';
import { refreshAbout } from '../../shared/AboutProvider';
import { facePath } from '../../shared/assistant';
import { commonCopy } from '../../shared/copy';
import { useToast } from '../../shared/toast';
import { AssistantAvatar } from './AssistantCard';
import { identityCopy } from './identityCopy';
import '../settings/settings.css';
import './chat.css';

const TYPES = ['image/jpeg', 'image/png', 'image/webp'];
const MAX_BYTES = 12 * 1024 * 1024;

type Busy = 'save' | 'import' | 'generate' | 'refine' | 'choose' | 'drop' | 'expressions' | 'dropExpressions' | 'auto' | 'forget' | null;

function readAsDataUrl(file: File): Promise<string> {
  return new Promise((resolve, reject) => {
    const reader = new FileReader();
    reader.onload = () => resolve(String(reader.result));
    reader.onerror = () => reject(reader.error ?? new Error('unreadable'));
    reader.readAsDataURL(file);
  });
}

/** The server's own sentence when it has one in the user's language, else ours. */
function reason(error: unknown): string {
  const copy = identityCopy;
  if (isHubError(error) && ['invalid', 'not_available', 'upstream', 'rate_limited', 'conflict'].includes(error.code) && error.detail) {
    return error.detail;
  }
  return copy.failed;
}

export function IdentityScreen() {
  const copy = identityCopy;
  const titleId = useId();
  const query = useQuery({ ...identityQuery(hub), retry: false });
  return (
    <section className="settings assistant assistant-card" aria-labelledby={titleId}>
      <Link className="button button--plain settings__back" to={paths.assistantCard()}>
        <Icon name="back" size={14} />
        {copy.back}
      </Link>
      <h1 className="t-title2" id={titleId}>
        {copy.title}
      </h1>
      {query.data ? (
        <IdentityForm identity={query.data} />
      ) : query.isError ? (
        <div className="form-card identity__section" role="alert">
          <p className="t-body">{isHubError(query.error, 'not_found') ? copy.notHere : copy.loadFailed}</p>
          {isHubError(query.error, 'not_found') ? null : (
            <button type="button" className="button" onClick={() => void query.refetch()}>
              {commonCopy.retry}
            </button>
          )}
        </div>
      ) : (
        <p className="t-footnote t-secondary" aria-busy="true">
          {commonCopy.loading}
        </p>
      )}
    </section>
  );
}

function IdentityForm({ identity }: { identity: Identity }) {
  const copy = identityCopy;
  const queryClient = useQueryClient();
  const toast = useToast();
  const nameId = useId();
  const personaId = useId();
  const describeId = useId();
  const fileInput = useRef<HTMLInputElement>(null);
  const [name, setName] = useState(identity.name);
  const [persona, setPersona] = useState(identity.persona);
  const [description, setDescription] = useState('');
  const [picked, setPicked] = useState<string | null>(identity.face);
  const [busy, setBusy] = useState<Busy>(null);
  const [progress, setProgress] = useState('');
  const [problem, setProblem] = useState<{ where: 'identity' | 'face'; text: string } | null>(null);

  const versions = identity.versions;
  const shown: FaceVersion | undefined = versions.find((v) => v.id === picked);
  const dirty = name.trim() !== identity.name || persona.trim() !== identity.persona;

  async function run(what: Exclude<Busy, null>, where: 'identity' | 'face', action: () => Promise<{ identity: Identity; version?: FaceVersion }>) {
    setBusy(what);
    setProblem(null);
    try {
      const answer = await action();
      queryClient.setQueryData(identityKey, answer.identity);
      if (answer.version) setPicked(answer.version.id);
      // The name and the chosen face are drawn everywhere from `/about`.
      if (answer.identity.name !== identity.name || answer.identity.face !== identity.face) void refreshAbout(queryClient);
      return answer;
    } catch (error) {
      setProblem({ where, text: reason(error) });
      return null;
    } finally {
      setBusy(null);
    }
  }

  async function save(event: FormEvent) {
    event.preventDefault();
    const changes: { name?: string; persona?: string } = {};
    if (name.trim() !== identity.name) changes.name = name.trim();
    if (persona.trim() !== identity.persona) changes.persona = persona;
    const answer = await run('save', 'identity', () => putIdentity(hub, changes));
    if (answer) {
      setName(answer.identity.name);
      setPersona(answer.identity.persona);
      toast.show({ text: copy.saved });
    }
  }

  async function backToServer(field: 'name' | 'persona') {
    const answer = await run('save', 'identity', () => putIdentity(hub, { [field]: null }));
    if (answer) {
      setName(field === 'name' ? answer.identity.name : name);
      setPersona(field === 'persona' ? answer.identity.persona : persona);
    }
  }

  async function onFile(event: ChangeEvent<HTMLInputElement>) {
    const file = event.target.files?.[0];
    event.target.value = '';
    if (!file) return;
    if (!TYPES.includes(file.type)) return setProblem({ where: 'face', text: copy.wrongType });
    if (file.size > MAX_BYTES) return setProblem({ where: 'face', text: copy.tooBig });
    await run('import', 'face', async () => importFace(hub, await readAsDataUrl(file)));
  }

  async function generate(from: string | null) {
    const answer = await run(from ? 'refine' : 'generate', 'face', () => generateFace(hub, description.trim(), from));
    if (answer) setDescription('');
  }

  /** One picture per press of the provider's: made one after the other, those made kept when one fails. */
  async function makeExpressions(version: FaceVersion, names: string[]) {
    setBusy('expressions');
    setProblem(null);
    try {
      for (const [index, name] of names.entries()) {
        setProgress(copy.makingExpression(index + 1, names.length));
        const answer = await makeExpression(hub, version.id, name);
        queryClient.setQueryData(identityKey, answer.identity);
      }
    } catch (error) {
      setProblem({ where: 'face', text: reason(error) });
    } finally {
      setBusy(null);
      // The chat draws the chosen face's expressions from `/about`.
      if (version.id === identity.face) void refreshAbout(queryClient);
    }
  }

  const generation = identity.generation;
  // Absent from a server that has no expressions: the face stays the one picture.
  const offered = identity.expressions;
  const looks = Object.entries(shown?.expressions ?? {});
  const missing = (offered?.names ?? []).filter((name) => !shown?.expressions?.[name]);
  const custom = offered?.custom ?? [];
  const auto = offered?.auto;
  const locked = busy !== null;
  return (
    <>
      <form className="form-card identity__section" onSubmit={(event) => void save(event)}>
        <div className="field">
          <label className="field__label" htmlFor={nameId}>
            {copy.name}
          </label>
          <input
            id={nameId}
            className="field__input"
            value={name}
            maxLength={identity.name_limit}
            autoComplete="off"
            onChange={(event) => setName(event.target.value)}
          />
          <span className="field__help">{copy.nameHelp}</span>
        </div>
        <div className="field">
          <label className="field__label" htmlFor={personaId}>
            {copy.persona}
          </label>
          <textarea
            id={personaId}
            className="field__input identity__persona"
            value={persona}
            maxLength={identity.persona_limit}
            onChange={(event) => setPersona(event.target.value)}
          />
          <span className="field__help">{copy.personaHelp}</span>
          {identity.persona_source === 'file' && identity.persona ? <span className="field__help">{copy.personaFromFile}</span> : null}
        </div>
        {identity.restart_needed ? <p className="t-footnote t-secondary">{copy.restart}</p> : null}
        {problem?.where === 'identity' ? (
          <p className="t-footnote assistant-card__waits" role="alert">
            {problem.text}
          </p>
        ) : null}
        <div className="identity__actions">
          <PendingButton type="submit" className="button--primary" pending={busy === 'save'} disabled={!dirty || !name.trim() || locked}>
            {copy.save}
          </PendingButton>
          {identity.name_set_here ? (
            <button type="button" className="button button--plain" disabled={locked} onClick={() => void backToServer('name')}>
              {copy.serverName}
            </button>
          ) : null}
          {identity.persona_source === 'app' ? (
            <button type="button" className="button button--plain" disabled={locked} onClick={() => void backToServer('persona')}>
              {copy.serverPersona}
            </button>
          ) : null}
        </div>
      </form>

      <div className="form-card identity__section" data-testid="identity-face">
        <h2 className="t-headline">{copy.face}</h2>
        <div className="identity__picked">
          <AssistantAvatar size={120} image={shown ? facePath(shown.image) : null} />
          {shown ? (
            <p className="t-footnote t-secondary">{shown.id === identity.face ? copy.inUse : copy.notYet}</p>
          ) : (
            <p className="t-footnote t-secondary">{copy.noFace}</p>
          )}
        </div>
        {versions.length > 0 ? (
          <ul className="identity__versions" aria-label={copy.versions}>
            {versions.map((version, index) => (
              <li key={version.id}>
                <button
                  type="button"
                  className="identity__version"
                  aria-pressed={version.id === picked}
                  aria-label={[copy.version(index + 1), version.description, version.id === identity.face ? copy.current : ''].filter(Boolean).join(', ')}
                  onClick={() => setPicked(version.id)}
                >
                  <AssistantAvatar size={48} image={facePath(version.image)} />
                </button>
              </li>
            ))}
          </ul>
        ) : null}
        <div className="identity__actions">
          {shown && shown.id !== identity.face ? (
            <>
              <PendingButton className="button--primary" pending={busy === 'choose'} disabled={locked} onClick={() => void run('choose', 'face', () => chooseFace(hub, shown.id))}>
                {copy.use}
              </PendingButton>
              <button
                type="button"
                className="button button--plain button--destructive-text"
                disabled={locked}
                onClick={() => void run('drop', 'face', () => dropFaceVersion(hub, shown.id)).then((done) => done && setPicked(done.identity.face))}
              >
                {copy.dropVersion}
              </button>
            </>
          ) : null}
          {identity.face ? (
            <button
              type="button"
              className="button button--plain button--destructive-text"
              disabled={locked}
              onClick={() => void run('choose', 'face', () => chooseFace(hub, null))}
            >
              {copy.removeFace}
            </button>
          ) : null}
        </div>

        {shown && offered ? (
          <div className="field" data-testid="identity-expressions">
            <span className="field__label">{copy.expressions}</span>
            <span className="field__help">{copy.expressionsHelp}</span>
            {looks.length > 0 ? (
              <ul className="identity__versions" aria-label={copy.expressions}>
                {looks.map(([name, image]) => (
                  <li key={name} className="identity__look">
                    <AssistantAvatar size={48} image={facePath(image)} />
                    <span className="t-footnote t-secondary">{copy.expressionNames[name] ?? name}</span>
                  </li>
                ))}
              </ul>
            ) : (
              <span className="field__help">{copy.noExpressions}</span>
            )}
            {offered.available && missing.length > 0 ? <span className="field__help">{copy.expressionsBilled(generation.provider ?? '')}</span> : null}
            <div className="identity__actions">
              {offered.available && missing.length > 0 ? (
                <PendingButton
                  pending={busy === 'expressions'}
                  expecting="long"
                  stage={progress}
                  stages={[progress]}
                  disabled={locked}
                  onClick={() => void makeExpressions(shown, missing)}
                >
                  {looks.length > 0 ? copy.makeMissing(missing.length) : copy.makeExpressions(missing.length)}
                </PendingButton>
              ) : null}
              {looks.length > 0 ? (
                <button
                  type="button"
                  className="button button--plain button--destructive-text"
                  disabled={locked}
                  onClick={() =>
                    void run('dropExpressions', 'face', () => dropExpressions(hub, shown.id)).then((done) => {
                      if (done && shown.id === identity.face) void refreshAbout(queryClient);
                    })
                  }
                >
                  {copy.dropExpressions}
                </button>
              ) : null}
            </div>
            {auto ? (
              <>
                <label className="identity__auto">
                  <input
                    type="checkbox"
                    role="switch"
                    checked={auto.enabled}
                    disabled={locked || (!offered.available && !auto.enabled)}
                    onChange={(event) => void run('auto', 'face', () => setAutoExpressions(hub, event.target.checked))}
                  />
                  <span>{copy.autoExpressions}</span>
                </label>
                <span className="field__help">{copy.autoExpressionsHelp(auto.limit)}</span>
              </>
            ) : null}
            {custom.length > 0 ? (
              <ul className="identity__custom" aria-label={copy.customExpressions}>
                {custom.map((added) => (
                  <li key={added.name}>
                    <span>
                      {added.name} <span className="t-footnote t-secondary">{added.look}</span>
                    </span>
                    <button
                      type="button"
                      className="button button--plain button--destructive-text"
                      disabled={locked}
                      onClick={() =>
                        void run('forget', 'face', () => forgetExpression(hub, added.name)).then((done) => {
                          if (done) void refreshAbout(queryClient);
                        })
                      }
                    >
                      {copy.forgetExpression(added.name)}
                    </button>
                  </li>
                ))}
              </ul>
            ) : null}
          </div>
        ) : null}

        <div className="field">
          <input ref={fileInput} type="file" accept={TYPES.join(',')} hidden data-testid="identity-file" onChange={(event) => void onFile(event)} />
          <PendingButton pending={busy === 'import'} disabled={locked} onClick={() => fileInput.current?.click()}>
            {copy.importPicture}
          </PendingButton>
          <span className="field__help">{copy.importHelp}</span>
        </div>

        {generation.available ? (
          <div className="field">
            <label className="field__label" htmlFor={describeId}>
              {copy.describe}
            </label>
            <input
              id={describeId}
              className="field__input"
              value={description}
              maxLength={generation.description_limit}
              placeholder={shown ? copy.describeChange : copy.describeNew}
              onChange={(event) => setDescription(event.target.value)}
            />
            <span className="field__help">{copy.billed(generation.provider ?? '')}</span>
            <div className="identity__actions">
              <PendingButton
                pending={busy === 'generate'}
                expecting="long"
                stage={copy.generating}
                stages={[copy.generating]}
                disabled={!description.trim() || locked}
                onClick={() => void generate(null)}
              >
                {copy.generate}
              </PendingButton>
              {shown ? (
                <PendingButton
                  pending={busy === 'refine'}
                  expecting="long"
                  stage={copy.generating}
                  stages={[copy.generating]}
                  disabled={!description.trim() || locked}
                  onClick={() => void generate(shown.id)}
                >
                  {copy.refine}
                </PendingButton>
              ) : null}
            </div>
          </div>
        ) : (
          <div className="field">
            <p className="t-footnote t-secondary">{copy.noProvider}</p>
            <Link className="button button--plain" to={paths.features()}>
              {copy.openFeatures}
            </Link>
          </div>
        )}
        {problem?.where === 'face' ? (
          <p className="t-footnote assistant-card__waits" role="alert">
            {problem.text}
          </p>
        ) : null}
      </div>
    </>
  );
}
