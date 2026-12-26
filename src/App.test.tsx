import { describe, expect, it } from 'vitest';
import { renderToStaticMarkup } from 'react-dom/server';
import App from './App';
import CreatorPortal from './CreatorPortal';
import ProductCard from './ProductCard';
import CreatorDirectory, { CreatorProfilePage } from './CreatorDirectory';
import CreatorProfileEditor from './CreatorProfileEditor';
import CartPanel from './CommerceCart';

describe('KREATIVE POD marketplace shell', () => {
  it('presents one unified marketplace without claiming checkout is available', () => {
    const html = renderToStaticMarkup(<App />);
    expect(html).toContain('MADE BY PEOPLE WITH IDEAS');
    expect(html).toContain('Original work, made by independent people with something to share.');
    expect(html).toContain('A single marketplace checkout is planned. Ordering is not yet available.');
    expect(html).not.toContain('One simple checkout');
    expect(html).not.toContain('One cart and one checkout for the whole marketplace.');
  });

  it('shows the authenticated bag area without enabling checkout', () => {
    const html = renderToStaticMarkup(<CartPanel />);
    expect(html).toContain('id=\"cart\"');
    expect(html).toContain('YOUR BAG');
    expect(html).not.toContain('Checkout is not yet available');
    expect(html).toContain('Connect the KREATIVE POD account service');
  });

  it('renders an accessible, actionable public product card', () => {
    const html = renderToStaticMarkup(<ProductCard product={{ id: 'product-1', name: 'Adventure Tee', description: 'The adventure tee for outdoor lovers', product_type: 'physical', currency: 'KES', base_price_minor: 80000 }} creatorName="MJ-TEES" isSaved={false} onOpen={() => undefined} onToggleSaved={() => undefined} />);
    expect(html).toContain('aria-label="View Adventure Tee"');
    expect(html).toContain('View product');
    expect(html).toContain('MJ-TEES');
    expect(html).toContain('KES 800.00');
    expect(html).toContain('Photo temporarily unavailable');
  });

  it('renders a public creators directory link and directory heading', () => {
    const html = renderToStaticMarkup(<App />);
    expect(html).toContain('href="#creators"');
    expect(html).toContain('Meet the');
    expect(html).toContain('creators.');
  });

  it('lists approved public creator profiles with profile links', () => {
    const html = renderToStaticMarkup(<CreatorDirectory creators={[
      { user_id: 'creator-1', slug: 'mj', display_name: 'MJ-TEES', bio: 'Original apparel and print designs.', avatar_path: null },
      { user_id: 'creator-2', slug: 'cate', display_name: 'Art and Jewels', bio: 'Handmade accessories.', avatar_path: null },
    ]} />);
    expect(html).toContain('MJ-TEES');
    expect(html).toContain('Art and Jewels');
    expect(html).toContain('href="#creator/mj"');
    expect(html).toContain('href="#creator/cate"');
  });

  it('renders a creator profile and only the supplied published products', () => {
    const html = renderToStaticMarkup(<CreatorProfilePage
      creator={{ user_id: 'creator-1', slug: 'mj', display_name: 'MJ-TEES', bio: 'Original apparel.', avatar_path: null }}
      products={[{ id: 'product-1', creator_id: 'creator-1', name: 'Adventure Tee', description: 'The adventure tee for outdoor lovers', product_type: 'physical', currency: 'KES', base_price_minor: 80000 }]}
      onBack={() => undefined}
      onOpenProduct={() => undefined}
    />);
    expect(html).toContain('CREATOR PROFILE');
    expect(html).toContain('Adventure Tee');
    expect(html).toContain('Back to creators');
    expect(html).not.toContain('Handmade Beaded Bracelet');
  });

  it('does not publish local development setup instructions or enable disconnected auth', () => {
    const html = renderToStaticMarkup(<App />);
    expect(html).not.toContain('Development setup:');
    expect(html).not.toContain('Account registration and sign-in are not yet available.');
    expect(html).not.toContain('Create your account');
    expect(html).toContain('href=\"#account\"');
  });

  it('keeps account access on its own page and creator presence inside the shared marketplace', () => {
    const html = renderToStaticMarkup(<App />);
    expect(html).toContain('creator workspace');
    expect(html).not.toContain('separate storefront website');
    expect(html).toContain('href=\"#account\"');
    expect(html).not.toContain('Create your account');
  });

  it('renders the private portal loading state before account checks finish', () => {
    const html = renderToStaticMarkup(<CreatorPortal />);
    expect(html).toContain('Loading your secure workspace');
    expect(html).not.toContain('Approve creator');
    expect(html).not.toContain('Reject application');
  });


  it('renders creator-owned profile fields and image upload constraints', () => {
    const html = renderToStaticMarkup(<CreatorProfileEditor
      profile={{ user_id: 'creator-1', slug: 'mj', display_name: 'MJ-TEES', bio: 'Original apparel.', avatar_path: null }}
      onSaved={() => undefined}
    />);
    expect(html).toContain('Public creator profile');
    expect(html).toContain('Display name');
    expect(html).toContain('About your work');
    expect(html).toContain('Profile image');
    expect(html).toContain('Cover image');
    expect(html).toContain('accept="image/jpeg,image/png,image/webp,image/avif"');
    expect(html).toContain('max 2 MB');
    expect(html).toContain('Save profile');
  });

});
