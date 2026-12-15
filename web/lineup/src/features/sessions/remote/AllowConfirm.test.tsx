import { render, screen } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { describe, expect, it, vi } from 'vitest';
import { AllowConfirm } from './AllowConfirm';

const show = (props: Partial<Parameters<typeof AllowConfirm>[0]> = {}) => {
  const onAllow = vi.fn();
  const onCancel = vi.fn();
  render(
    <AllowConfirm
      title="Run a command"
      riskNote="Risky: deletes files"
      summary="rm -rf build"
      detail="rm -rf build"
      labels={{ cancel: 'Cancel', allow: 'Allow' }}
      working={false}
      onCancel={onCancel}
      onAllow={onAllow}
      {...props}
    />,
  );
  return { onAllow, onCancel };
};

describe('AllowConfirm', () => {
  it('focuses Cancel, so Enter twice never allows', async () => {
    const { onAllow, onCancel } = show();
    expect(screen.getByRole('button', { name: 'Cancel' })).toHaveFocus();
    const user = userEvent.setup();
    await user.keyboard('{Enter}{Enter}');
    expect(onAllow).not.toHaveBeenCalled();
    expect(onCancel).toHaveBeenCalled();
  });

  it('takes no Allow press until it has settled', async () => {
    const { onAllow } = show();
    const user = userEvent.setup();
    await user.click(screen.getByRole('button', { name: 'Allow' }));
    expect(onAllow).not.toHaveBeenCalled();
  });

  it('shows the risk note and what is allowed, and does not style Allow as primary', () => {
    show();
    expect(screen.getByRole('note')).toHaveTextContent('Risky: deletes files');
    expect(screen.getAllByText('rm -rf build').length).toBeGreaterThan(0);
    expect(screen.getByRole('button', { name: 'Allow' })).not.toHaveClass('button--primary');
  });
});
