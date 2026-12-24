/**
 * « Demander à <assistant> » (DESIGN §7.7, native `AskAssistantSheet`): the ingredients as chips, how many
 * recipes, the time and the people, and the message they write, which stays editable. Once the
 * person changes it, it is theirs: the options no longer rewrite it until "Réécrire d’après les
 * options". Only the text is sent; the assistant answers in its chat.
 */

import { useId, useRef, useState, type FormEvent, type KeyboardEvent } from 'react';
import { isHubError } from '../../api/errors';
import type { StepsGuide } from '../../api/guides';
import { hub } from '../../api/hub';
import { newIdempotencyKey } from '../../api/client';
import { sendAssistantRequest } from '../../api/assistant';
import { Dialog } from '../../design/Dialog';
import { Icon } from '../../design/Icon';
import { PendingButton } from '../../design/PendingButton';
import { commonCopy, errorMessage } from '../../shared/copy';
import { number } from '../../shared/format';
import { useToast } from '../../shared/toast';
import { durationText, recipesCopy as copy } from './copy';
import { assistantRequestStore } from './assistantRequest';
import {
  addIngredients,
  ASK_COUNTS,
  ASK_INGREDIENT_LIMIT,
  ASK_PEOPLE,
  ASK_TEXT_LIMIT,
  ASK_TIMES,
  askPrompt,
  startingIngredients,
} from './model';

export function AskAssistantDialog({
  guide,
  kind = 'recipe',
  onClose,
}: {
  guide?: StepsGuide | null;
  /** Recipes have their options; a guide only asks what the person wants to do. */
  kind?: 'recipe' | 'guide';
  onClose: () => void;
}) {
  const ids = useId();
  const toast = useToast();
  const [ingredients, setIngredients] = useState<string[]>(() => startingIngredients(guide));
  const [typed, setTyped] = useState('');
  const [subject, setSubject] = useState('');
  const [count, setCount] = useState(3);
  const [maxMinutes, setMaxMinutes] = useState<number | null>(null);
  const [servings, setServings] = useState<number | null>(null);
  const [own, setOwn] = useState<string | null>(null);
  const [sending, setSending] = useState(false);
  const key = useRef(newIdempotencyKey());
  const ingredientField = useRef<HTMLInputElement>(null);

  const wanted = subject.trim();
  const generated =
    kind === 'recipe' ? askPrompt(ingredients, count, maxMinutes, servings) : wanted ? copy.ask.guidePrompt(wanted) : '';
  const text = own ?? generated;
  const trimmed = text.trim();

  const add = () => {
    setIngredients((current) => addIngredients(current, typed));
    setTyped('');
    ingredientField.current?.focus();
  };

  const onIngredientKey = (event: KeyboardEvent<HTMLInputElement>) => {
    if (event.key === 'Enter') {
      event.preventDefault();
      add();
    }
  };

  const send = async (event?: FormEvent) => {
    event?.preventDefault();
    if (!trimmed || sending) return;
    setSending(true);
    try {
      const { request } = await sendAssistantRequest(hub, trimmed, key.current);
      assistantRequestStore.set({ ...request, asked: kind });
      toast.show({ text: copy.toast.asked });
      onClose();
    } catch (error) {
      if (!isHubError(error)) throw error;
      const sentence = error.code === 'disabled' ? copy.ask.disabled : errorMessage(error);
      toast.show({
        text: `${commonCopy.state.sendFailed} · ${sentence}`,
        action: error.code === 'disabled' ? undefined : { label: commonCopy.retry, onClick: () => void send() },
      });
    } finally {
      setSending(false);
    }
  };

  return (
    <Dialog
      title={copy.ask.title}
      onClose={onClose}
      footer={
        <>
          <button type="button" className="button" onClick={onClose}>
            {commonCopy.cancel}
          </button>
          <PendingButton type="submit" form={`${ids}-form`} className="button--primary" pending={sending} expecting="seconds" disabled={!trimmed && !sending}>
            <Icon name="paperplane" size={14} />
            {copy.ask.send}
          </PendingButton>
        </>
      }
    >
      <form id={`${ids}-form`} className="dialog-form" onSubmit={(event) => void send(event)} noValidate>
        {kind === 'guide' ? (
          <section className="form-section" aria-label={copy.ask.subject}>
            <h3 className="t-section-header form-section-title">
              <label htmlFor={`${ids}-subject`}>{copy.ask.subject}</label>
            </h3>
            <div className="form-card">
              <div className="form-row">
                <input
                  id={`${ids}-subject`}
                  className="form-input"
                  placeholder={copy.ask.subjectHint}
                  value={subject}
                  onChange={(event) => setSubject(event.target.value)}
                  data-autofocus
                />
              </div>
            </div>
            <p className="t-subheadline t-secondary form-footnote">{copy.guideIntro}</p>
          </section>
        ) : (
          <>
            <section className="form-section" aria-label={copy.ask.ingredients}>
              <h3 className="t-section-header form-section-title">{copy.ask.ingredients}</h3>
              <div className="form-card">
                {ingredients.length > 0 ? (
                  <div className="form-row form-chips ask-chips">
                    {ingredients.map((name) => (
                      <button
                        key={name}
                        type="button"
                        className="ask-chip"
                        aria-label={copy.ask.remove(name)}
                        onClick={() => setIngredients((current) => current.filter((other) => other !== name))}
                      >
                        {name}
                        <Icon name="close" size={11} />
                      </button>
                    ))}
                  </div>
                ) : null}
                <div className="form-row">
                  <input
                    ref={ingredientField}
                    className="form-input"
                    aria-label={copy.ask.ingredients}
                    placeholder={copy.ask.ingredientPlaceholder}
                    value={typed}
                    onChange={(event) => setTyped(event.target.value)}
                    onKeyDown={onIngredientKey}
                    data-autofocus
                  />
                  <button
                    type="button"
                    className="button button--plain"
                    disabled={!typed.trim() || ingredients.length >= ASK_INGREDIENT_LIMIT}
                    onClick={add}
                  >
                    {copy.ask.add}
                  </button>
                </div>
              </div>
            </section>

            <section className="form-section" aria-label={copy.ask.options}>
              <h3 className="t-section-header form-section-title">{copy.ask.options}</h3>
              <div className="form-card">
                <div className="form-row">
                  <span id={`${ids}-count`}>{copy.ask.count}</span>
                  <span className="form-row__end" role="group" aria-labelledby={`${ids}-count`}>
                    <button
                      type="button"
                      className="button button--icon"
                      aria-label={copy.ask.fewer}
                      disabled={count <= ASK_COUNTS.min}
                      onClick={() => setCount((value) => Math.max(ASK_COUNTS.min, value - 1))}
                    >
                      <Icon name="minus" size={14} />
                    </button>
                    <output className="recipe-stepper__value" aria-live="polite">
                      {number(count)}
                    </output>
                    <button
                      type="button"
                      className="button button--icon"
                      aria-label={copy.ask.more}
                      disabled={count >= ASK_COUNTS.max}
                      onClick={() => setCount((value) => Math.min(ASK_COUNTS.max, value + 1))}
                    >
                      <Icon name="plus" size={14} />
                    </button>
                  </span>
                </div>
                <div className="form-row">
                  <label htmlFor={`${ids}-time`}>{copy.ask.maxTime}</label>
                  <select
                    id={`${ids}-time`}
                    className="field__input"
                    value={maxMinutes ?? ''}
                    onChange={(event) => setMaxMinutes(event.target.value ? Number(event.target.value) : null)}
                  >
                    <option value="">{copy.ask.any}</option>
                    {ASK_TIMES.map((minutes) => (
                      <option key={minutes} value={minutes}>
                        {durationText(minutes * 60)}
                      </option>
                    ))}
                  </select>
                </div>
                <div className="form-row">
                  <label htmlFor={`${ids}-people`}>{copy.ask.servings}</label>
                  <select
                    id={`${ids}-people`}
                    className="field__input"
                    value={servings ?? ''}
                    onChange={(event) => setServings(event.target.value ? Number(event.target.value) : null)}
                  >
                    <option value="">{copy.ask.any}</option>
                    {ASK_PEOPLE.map((people) => (
                      <option key={people} value={people}>
                        {number(people)}
                      </option>
                    ))}
                  </select>
                </div>
              </div>
            </section>

          </>
        )}

        <section className="form-section" aria-label={copy.ask.message}>
          <h3 className="t-section-header form-section-title">
            <label htmlFor={`${ids}-message`}>{copy.ask.message}</label>
          </h3>
          <div className="form-card">
            <textarea
              id={`${ids}-message`}
              className="form-input form-textarea"
              rows={4}
              maxLength={ASK_TEXT_LIMIT}
              value={text}
              onChange={(event) => setOwn(event.target.value === generated ? null : event.target.value)}
            />
            {own !== null ? (
              <div className="form-row">
                <button type="button" className="button button--plain" onClick={() => setOwn(null)}>
                  <Icon name="restore" size={14} />
                  {copy.ask.rewrite}
                </button>
              </div>
            ) : null}
          </div>
          <p className="t-subheadline t-secondary form-footnote ask-footnote">
            <span>{copy.ask.footnote}</span>
            {text.length >= ASK_TEXT_LIMIT * 0.9 ? (
              <span className={`form-counter${text.length >= ASK_TEXT_LIMIT ? ' form-counter--full' : ''}`}>
                {copy.ask.counter(number(text.length), number(ASK_TEXT_LIMIT))}
              </span>
            ) : null}
          </p>
        </section>
      </form>
    </Dialog>
  );
}
