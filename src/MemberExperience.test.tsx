import { act } from 'react';
import { createRoot, type Root } from 'react-dom/client';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import MemberExperience from './MemberExperience';

const mocks = vi.hoisted(() => ({
  getUser: vi.fn(),
  from: vi.fn(),
  rpc: vi.fn(),
  invoke: vi.fn(),
}));

vi.mock('./lib/supabase', () => ({
  supabase: { auth: { getUser: mocks.getUser }, from: mocks.from, rpc: mocks.rpc, functions: { invoke: mocks.invoke } },
}));

describe('member experience hosted-schema safety boundary', () => {
  let host: HTMLDivElement;
  let root: Root;

  beforeEach(() => {
    mocks.getUser.mockResolvedValue({ data: { user: { id: 'member-a', email: 'member-a@example.test' } }, error: null });
    mocks.from.mockReset();
    mocks.rpc.mockReset();
    mocks.invoke.mockReset();
    host = document.createElement('div');
    document.body.appendChild(host);
    root = createRoot(host);
  });

  afterEach(async () => {
    await act(async () => root.unmount());
    host.remove();
    vi.clearAllMocks();
  });

  it('shows authenticated account identity without querying unverified member tables', async () => {
    await act(async () => {
      root.render(<MemberExperience />);
      await new Promise(resolve => setTimeout(resolve, 0));
    });
    expect((host.querySelector('input[aria-label="Email address"]') as HTMLInputElement).value).toBe('member-a@example.test');
    expect(host.textContent).toContain('Shortlist temporarily unavailable');
    expect(host.textContent).toContain('Order history temporarily unavailable');
    expect(host.textContent).toContain('Notifications temporarily unavailable');
    expect(mocks.from).not.toHaveBeenCalled();
    expect(mocks.rpc).not.toHaveBeenCalled();
    expect(mocks.invoke).not.toHaveBeenCalled();
  });

  it('does not expose member features without an authenticated session', async () => {
    mocks.getUser.mockResolvedValue({ data: { user: null }, error: null });
    await act(async () => {
      root.render(<MemberExperience />);
      await new Promise(resolve => setTimeout(resolve, 0));
    });
    expect(host.textContent).toContain('Sign in to continue');
    expect(host.textContent).not.toContain('member-a@example.test');
    expect(mocks.from).not.toHaveBeenCalled();
    expect(mocks.rpc).not.toHaveBeenCalled();
    expect(mocks.invoke).not.toHaveBeenCalled();
  });
});
