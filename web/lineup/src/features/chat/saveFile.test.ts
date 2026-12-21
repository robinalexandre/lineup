import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { saveFile } from './saveFile';

const pdf = () => new Blob(['%PDF-1.7'], { type: 'application/pdf' });
const NAME = 'Report 2026 v2.pdf';

function pointer(coarse: boolean) {
  vi.spyOn(window, 'matchMedia').mockImplementation(
    (query: string) => ({ matches: coarse && query === '(pointer: coarse)', media: query }) as MediaQueryList,
  );
}

function sharing(share: (data: ShareData) => Promise<void>) {
  const spy = vi.fn(share);
  Object.assign(navigator, { canShare: () => true, share: spy });
  return spy;
}

let downloads: string[];

beforeEach(() => {
  downloads = [];
  Object.assign(URL, { createObjectURL: vi.fn(() => 'blob:file'), revokeObjectURL: vi.fn() });
  vi.spyOn(HTMLAnchorElement.prototype, 'click').mockImplementation(function (this: HTMLAnchorElement) {
    expect(this.isConnected).toBe(true);
    downloads.push(this.download);
  });
});

afterEach(() => {
  vi.restoreAllMocks();
  Object.assign(navigator, { canShare: undefined, share: undefined });
});

describe('saveFile', () => {
  it('downloads under the file name with a mouse, even where sharing exists', async () => {
    pointer(false);
    const share = sharing(async () => undefined);
    await saveFile(pdf(), NAME);
    expect(downloads).toEqual([NAME]);
    expect(share).not.toHaveBeenCalled();
    expect(document.querySelector('a[download]')).toBeNull();
  });

  it('opens the share sheet with the named file on a touch screen', async () => {
    pointer(true);
    const share = sharing(async () => undefined);
    await saveFile(pdf(), NAME);
    const shared = share.mock.calls[0]?.[0].files?.[0];
    expect(shared?.name).toBe(NAME);
    expect(shared?.type).toBe('application/pdf');
    expect(downloads).toEqual([]);
  });

  it('does nothing more when the user closes the share sheet', async () => {
    pointer(true);
    sharing(() => Promise.reject(new DOMException('closed', 'AbortError')));
    await saveFile(pdf(), NAME);
    expect(downloads).toEqual([]);
  });

  it('downloads when the share sheet is refused', async () => {
    pointer(true);
    sharing(() => Promise.reject(new DOMException('no gesture', 'NotAllowedError')));
    await saveFile(pdf(), NAME);
    expect(downloads).toEqual([NAME]);
  });

  it('downloads on a touch screen that cannot share files', async () => {
    pointer(true);
    await saveFile(pdf(), NAME);
    expect(downloads).toEqual([NAME]);
  });
});
