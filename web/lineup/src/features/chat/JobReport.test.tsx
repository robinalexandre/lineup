/** A coding job's report in the chat: folded, with what it asks of the user in sight. */

import { render, screen } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { expect, it } from 'vitest';
import { jobOf } from '../../api/chat';
import { MessageView } from './parts';
import { message } from './testing';

const HEAD = '🛠️ Job a3f1 « Cache des prix » attend ta réponse';
const DETAIL = 'Le cache est en place.\n\nVider le cache à chaque mise à jour ?';
const job = {
  id: 'a3f1',
  state: 'waiting',
  head: HEAD,
  detail: DETAIL,
  pull_request: 'https://github.com/me/shop/pull/12',
  needs: 'Vider le cache à chaque mise à jour ?',
};

function show(about: unknown) {
  render(
    <MessageView
      message={message(1, { kind: 'report', text: `**${HEAD}**\n\n${DETAIL}`, job: about })}
      first
      onDecide={() => Promise.resolve()}
      onAnswer={() => Promise.resolve()}
    />,
  );
}

it('shows the title, the question and the pull request, the report only once unfolded', async () => {
  show(job);
  expect(screen.getByText(HEAD)).toBeVisible();
  expect(screen.getByText('À toi')).toBeVisible();
  expect(screen.getAllByText(job.needs)[0]).toBeVisible();
  expect(screen.getByRole('link', { name: 'Pull request #12' })).toHaveAttribute('href', job.pull_request);
  expect(screen.getByText('Le cache est en place.')).not.toBeVisible();

  const unfold = screen.getByRole('button', { name: `Voir le détail, ${HEAD}` });
  expect(unfold).toHaveAttribute('aria-expanded', 'false');
  await userEvent.click(unfold);
  expect(screen.getByText('Le cache est en place.')).toBeVisible();
  const fold = screen.getByRole('button', { name: `Masquer le détail, ${HEAD}` });
  expect(fold).toHaveAttribute('aria-expanded', 'true');
  await userEvent.click(fold);
  expect(screen.getByText('Le cache est en place.')).not.toBeVisible();
});

it('has nothing to unfold when the report says no more', () => {
  show({ ...job, detail: '', needs: null, pull_request: null });
  expect(screen.getByText(HEAD)).toBeVisible();
  expect(screen.queryByRole('button', { name: /détail/ })).not.toBeInTheDocument();
  expect(screen.queryByText('À toi')).not.toBeInTheDocument();
});

it('shows the whole report from an older hub, or for any other report', () => {
  show(undefined);
  expect(screen.getByText('Le cache est en place.')).toBeVisible();
  expect(screen.queryByRole('button', { name: /détail/ })).not.toBeInTheDocument();
});

it('reads only what it knows how to fold', () => {
  expect(jobOf({ job: { ...job, state: 'from a later hub', more: 1 } })).toMatchObject({ head: HEAD, needs: job.needs });
  expect(jobOf({ job: { ...job, pull_request: 'javascript:alert(1)' } })?.pullRequest).toBeNull();
  expect(jobOf({ job: { ...job, head: 3 } })).toBeNull();
  expect(jobOf({ job: 'a3f1' })).toBeNull();
  expect(jobOf({})).toBeNull();
});
