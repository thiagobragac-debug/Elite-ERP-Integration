import { describe, expect, it } from 'vitest';

const fontes = import.meta.glob(
  [
    '../LandingPage.tsx',
    './**/*.{ts,tsx}',
    '../Inicio/**/*.{ts,tsx}',
    '../Auth/*.tsx',
    '../Legal/*.tsx',
    '../../contexts/SystemSettingsContext.tsx',
    '../Admin/SaaSAdminPanel/components/{LoginSettingsPage,LandingPageSettings}.tsx',
    '!**/*.test.*',
  ],
  { query: '?raw', import: 'default', eager: true }
) as Record<string, string>;

describe('promessas do site (LAND-05, LAND-06)', () => {
  it('nenhum texto público fala em colheita ou lavoura', () => {
    expect(Object.keys(fontes).length).toBeGreaterThan(15);
    const erradas = Object.entries(fontes).filter(([, t]) => /colheita|lavoura/i.test(t));
    expect(erradas.map(([p]) => p)).toEqual([]);
  });
  it('a FAQ diz em que aparelho balança e bastão funcionam', () => {
    const faq = fontes['./faq.ts'];
    expect(faq).toContain('Quais balanças e bastões funcionam?');
    expect(faq).toMatch(/No iPhone e no iPad o navegador não permite a conexão/);
  });
});
