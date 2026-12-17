import React from 'react';
import { describe, it, expect, vi } from 'vitest';
import { render, screen } from '@testing-library/react';
import { ProductForm } from './ProductForm';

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
      p === 'then' ? (res: (v: unknown) => void) => res({ data: [], error: null }) : () => q,
  });
  return { supabase: { from: () => q, rpc: () => q } };
});

describe('ProductForm — SAN-12 / SAN-19', () => {
  it('mostra as exigências do manejo e a apresentação do fármaco para produto', () => {
    render(
      <ProductForm
        isOpen
        onClose={() => undefined}
        onSubmit={() => undefined}
        initialData={{
          id: 'p1',
          tipo: 'produto',
          nome: 'eCG',
          unidade: 'ml',
          exige_receituario: true,
          concentracao: 200,
          unidade_concentracao: 'UI/ml',
        }}
      />
    );
    expect(screen.getByText(/Exige veterinário responsável/i)).toBeTruthy();
    expect(screen.getByText(/Exige receituário veterinário/i)).toBeTruthy();
    expect(screen.getByDisplayValue('UI/ml')).toBeTruthy();
    expect(screen.getByDisplayValue('200')).toBeTruthy();
  });
});
