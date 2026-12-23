import { describe, expect, it } from 'vitest';
import { renderToStaticMarkup } from 'react-dom/server';
import App from './App';
import CreatorPortal from './CreatorPortal';

describe('KREATIVE POD marketplace shell', () => {
  it('presents one unified marketplace and one shared checkout journey', () => {
    const html = renderToStaticMarkup(<App />);
    expect(html).toContain('ONE MARKETPLACE. MANY CREATIVE VOICES.');
    expect(html).toContain('One catalogue, filled with work worth discovering.');
    expect(html).toContain('One cart and one checkout for the whole marketplace.');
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
