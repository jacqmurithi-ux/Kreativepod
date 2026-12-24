import { describe, expect, it } from 'vitest';
import { renderToStaticMarkup } from 'react-dom/server';
import App from './App';
import CreatorPortal from './CreatorPortal';

describe('KREATIVE POD marketplace shell', () => {
  it('presents one unified marketplace without claiming checkout is available', () => {
    const html = renderToStaticMarkup(<App />);
    expect(html).toContain('ONE MARKETPLACE. MANY CREATIVE VOICES.');
    expect(html).toContain('One catalogue, filled with work worth discovering.');
    expect(html).toContain('A single marketplace checkout is planned. Ordering is not yet available.');
    expect(html).not.toContain('One simple checkout');
    expect(html).not.toContain('One cart and one checkout for the whole marketplace.');
  });

  it('makes public product cards open accessible product details without enabling checkout', () => {
    const html = renderToStaticMarkup(<App />);
    expect(html).toContain('aria-label="View');
    expect(html).toContain('View product');
    expect(html).toContain('Ordering is not yet available');
  });

  it('does not publish local development setup instructions or enable disconnected auth', () => {
    const html = renderToStaticMarkup(<App />);
    expect(html).not.toContain('Development setup:');
    expect(html).toContain('Account registration and sign-in are not yet available.');
    expect(html).toContain('disabled=""');
  });

  it('keeps creator presence inside the shared marketplace', () => {
    const html = renderToStaticMarkup(<App />);
    expect(html).toContain('creator workspace');
    expect(html).not.toContain('separate storefront website');
    expect(html).toContain('CREATOR APPLICATION');
    expect(html).toContain('Submit creator application');
  });

  it('renders the private portal loading state before account checks finish', () => {
    const html = renderToStaticMarkup(<CreatorPortal />);
    expect(html).toContain('Loading your secure workspace');
    expect(html).not.toContain('Approve creator');
    expect(html).not.toContain('Reject application');
  });

});
