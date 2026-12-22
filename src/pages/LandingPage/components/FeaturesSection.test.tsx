import { render, screen } from '@testing-library/react';
import { describe, expect, it, vi } from 'vitest';
import { FeaturesSection } from './FeaturesSection';

vi.mock('../../../contexts/SystemSettingsContext', () => ({
  useSystemSettings: () => ({ settings: { landing_features: [] } }),
}));

describe('grade de módulos da landing (LAN-11)', () => {
  it('cita os módulos de primeiro nível do sistema', () => {
    render(<FeaturesSection />);
    const titulos = screen.getAllByRole('heading', { level: 3 }).map((h) => h.textContent);
    for (const modulo of [
      'Bovinocultura',
      'Frota',
      'Compras',
      'Estoque',
      'Financeiro',
      'Vendas',
      'Mercado',
      'Relatórios',
    ]) {
      expect(titulos.join(' | ')).toContain(modulo);
    }
  });
});
