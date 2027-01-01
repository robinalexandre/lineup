import { describe, expect, it } from 'vitest';
import { proofOf } from './chat';
import { expiryOf } from './payments';

const PROOF = {
  kind: 'payment',
  action: 'Payer',
  text: 'Payer 49.90 EUR chez shop.example avec la carte Voyage •••• 4242',
  expires_at: '2026-11-26T14:40:00Z',
  amount: '49.90',
  currency: 'EUR',
  shop: 'shop.example',
  card: 'Voyage •••• 4242',
  destinations: 'pay.provider.example',
  also_shows: '',
  notice: 'Seul le prix affiché est contrôlé.',
};

describe('a payment to approve', () => {
  it('is read with everything the user checks', () => {
    expect(proofOf({ proof: PROOF })?.payment).toEqual({
      amount: '49.90',
      currency: 'EUR',
      shop: 'shop.example',
      card: 'Voyage •••• 4242',
      destinations: 'pay.provider.example',
      also_shows: '',
      notice: 'Seul le prix affiché est contrôlé.',
    });
  });

  it.each(['amount', 'currency', 'shop', 'card'])('is only ever declined without its %s', (field) => {
    expect(proofOf({ proof: { ...PROOF, [field]: undefined } })).toBeNull();
  });

  it('leaves the other proofs as they were', () => {
    expect(proofOf({ proof: { ...PROOF, kind: 'door' } })?.payment).toBeUndefined();
  });
});

describe('an expiry as typed', () => {
  it.each([
    ['12/30', 12, 30],
    ['3 / 2031', 3, 2031],
    ['0331', 3, 31],
  ])('%s', (typed, month, year) => {
    expect(expiryOf(typed)).toEqual({ exp_month: month, exp_year: year });
  });

  it.each(['13/30', '12', 'soon', ''])('refuses %s', (typed) => {
    expect(expiryOf(typed)).toBeNull();
  });
});
