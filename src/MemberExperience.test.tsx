import { describe, expect, it } from 'vitest';
import { renderToStaticMarkup } from 'react-dom/server';
import MemberExperience from './MemberExperience';

describe('member experience', () => {
  it('renders a safe loading state before account data resolves', () => {
    const html = renderToStaticMarkup(<MemberExperience />);
    expect(html).toContain('Loading your member space');
    expect(html).not.toContain('Saved products');
  });
});
