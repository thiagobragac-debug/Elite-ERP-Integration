import React from 'react';
import '@testing-library/jest-dom';
import { describe, expect, it, vi } from 'vitest';
import { fireEvent, render, screen, within } from '@testing-library/react';
import { ProductForm } from './ProductForm';

vi.mock('../../contexts/TenantContext', () => ({
  useTenant: () => ({ tenant: { id: 't1' }, activeTenantId: 't1', activeFarm: { id: 'f1' } }),
}));
vi.mock('../../hooks/useFormDraft', async () => {
  const R = await import('react');
  return {
    useFormDraft: (o: { initialState: Record<string, unknown> }) => {
      const [formData, setFormData] = R.useState(o.initialState);
      return { formData, setFormData, clearDraft: () => undefined };
    },
  };
});
vi.mock('../../lib/supabase', () => {
  const q: unknown = new Proxy(
    {},
    {
      get: (_t, p) =>
        p === 'then'
          ? (res: (v: unknown) => void) =>
              res({ data: [{ id: 'c1', nome: 'Vacina', tipo_item: 'produto' }], error: null })
          : () => q,
    }
  );
  return { supabase: { from: () => q, rpc: () => q } };
});

const abrir = (props: Partial<React.ComponentProps<typeof ProductForm>> = {}) =>
  render(<ProductForm isOpen onClose={vi.fn()} onSubmit={vi.fn()} {...props} />);
const grupo = (nome: string) => screen.getByRole('button', { name: new RegExp(`^${nome}`) });

describe('cadastro de insumo enxuto (V-09)', () => {
  it('abre com no máximo 8 campos e o resto recolhido', () => {
    abrir();
    expect(document.querySelectorAll('.tauze-field-group').length).toBeLessThanOrEqual(8);
    for (const g of ['Farmácia e carência', 'Nutrição', 'Estoque avançado', 'Fiscal']) {
      expect(grupo(g)).toHaveAttribute('aria-expanded', 'false');
    }
    expect(screen.queryByText('CEST')).not.toBeInTheDocument();
  });

  it('o bloco abre com um toque e mostra os campos', () => {
    abrir();
    fireEvent.click(grupo('Fiscal'));
    expect(screen.getByText('CEST')).toBeInTheDocument();
  });

  it('remédio já cadastrado abre com a carência à vista e avisa quantos campos têm valor', () => {
    abrir({
      initialData: {
        id: 'p1',
        tipo: 'produto',
        nome: 'IVERMECTINA',
        categoria: 'Medicamento',
        unidade: 'ml',
        carencia_abate_dias: 35,
        ncm: '3004',
      } as never,
    });
    expect(grupo('Farmácia e carência')).toHaveAttribute('aria-expanded', 'true');
    expect(screen.getByDisplayValue('35')).toBeInTheDocument();
    expect(within(grupo('Fiscal')).getByText('1 preenchido')).toBeInTheDocument();
  });

  it('erro em campo recolhido abre o bloco onde ele está', () => {
    const onSubmit = vi.fn();
    abrir({
      onSubmit,
      initialData: {
        id: 'p1',
        tipo: 'produto',
        nome: 'MILHO',
        unidade: 'kg',
        estoque_minimo: 10,
        ponto_pedido: 5,
      } as never,
    });
    expect(grupo('Estoque avançado')).toHaveAttribute('aria-expanded', 'false');
    fireEvent.click(screen.getByRole('button', { name: /Salvar Alterações/i }));
    expect(onSubmit).not.toHaveBeenCalled();
    expect(grupo('Estoque avançado')).toHaveAttribute('aria-expanded', 'true');
  });
});
