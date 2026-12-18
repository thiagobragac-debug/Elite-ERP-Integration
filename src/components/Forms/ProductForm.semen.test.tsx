import React from 'react';
import { describe, it, expect, vi } from 'vitest';
import { render, screen } from '@testing-library/react';
import { ProductForm } from './ProductForm';
import { CATEGORIAS_SEMEN } from '../../constants/livestock';

vi.mock('../../contexts/TenantContext', () => ({
  useTenant: () => ({
    tenant: { id: 't1' },
    activeTenantId: 't1',
    activeFarm: { id: 'f1' },
  }),
}));
vi.mock('../../hooks/useFormDraft', async () => {
  const React = await import('react');
  return {
    useFormDraft: (opts: { initialState: Record<string, unknown> }) => {
      const [formData, setFormData] = React.useState(opts.initialState);
      return { formData, setFormData, clearDraft: () => undefined };
    },
  };
});
vi.mock('../../lib/supabase', () => {
  const chain: Record<string, unknown> = {};
  const q = new Proxy(chain, {
    get: (_t, p) =>
      p === 'then'
        ? (res: (v: unknown) => void) => res({ data: [{ nome: 'Angus' }], error: null })
        : () => q,
  });
  return { supabase: { from: () => q, rpc: () => q } };
});

const abrir = (categoria: string, extra: Record<string, unknown> = {}) =>
  render(
    <ProductForm
      isOpen
      onClose={() => undefined}
      onSubmit={() => undefined}
      initialData={{
        id: 'p1',
        tipo: 'produto',
        nome: 'Sêmen X',
        unidade: 'dose',
        categoria,
        ...extra,
      }}
    />
  );

describe('ProductForm — REP-12(c): raça do sêmen', () => {
  it('reconhece a categoria Sêmen com ou sem acento e rejeita as outras', () => {
    expect(CATEGORIAS_SEMEN.test('Sêmen')).toBe(true);
    expect(CATEGORIAS_SEMEN.test('semen bovino')).toBe(true);
    expect(CATEGORIAS_SEMEN.test('Vacina')).toBe(false);
  });

  it('pede a raça do touro doador no produto de sêmen e mostra a raça já gravada', () => {
    abrir('Sêmen', { raca_semen: 'Angus' });
    expect(screen.getByText(/Raça do touro doador/i)).toBeTruthy();
    expect(screen.getByDisplayValue('Angus')).toBeTruthy();
  });

  it('não mostra o campo em produto de outra categoria', () => {
    abrir('Vacina');
    expect(screen.queryByText(/Raça do touro doador/i)).toBeNull();
  });
});
