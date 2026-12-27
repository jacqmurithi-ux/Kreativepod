const STORAGE_KEY = 'kp_guest_cart_credential_v1';

export function getGuestCartCredential(): string | null {
  try {
    const existing = window.localStorage.getItem(STORAGE_KEY);
    if (existing && /^[0-9a-f]{64}$/.test(existing)) return existing;
    const bytes = new Uint8Array(32);
    window.crypto.getRandomValues(bytes);
    const credential = Array.from(bytes, value => value.toString(16).padStart(2, '0')).join('');
    window.localStorage.setItem(STORAGE_KEY, credential);
    return credential;
  } catch {
    return null;
  }
}
