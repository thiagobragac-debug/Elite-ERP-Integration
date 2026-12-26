import React from 'react';
import { fireEvent, render, screen, waitFor } from '@testing-library/react';
import '@testing-library/jest-dom';
import { beforeEach, describe, expect, it, vi } from 'vitest';
import { AnimalForm } from './AnimalForm';

vi.mock('../../hooks/useCriacao', () => ({
  useCriacao: () => ({
    especies: ['bovino', 'equino'],
    escolhida: 'equino',
    especieId: 'equino',
  }),
}));
const conta = vi.hoisted(() => ({ tenant: undefined as unknown }));
vi.mock('../../contexts/TenantContext', () => ({
  useTenant: () => ({ activeTenantId: 'tenant-1', tenant: conta.tenant }),
}));
vi.mock('../../hooks/useParametrosPecuaria', () => ({
  useParametrosPecuaria: () => ({ pesoBoiGordo: 500, pesoVaca: 450, idadeVaca: 36 }),
}));

const gravados = vi.hoisted(() => [] as string[]);
vi.mock('../../lib/supabase', () => ({
  supabase: {
    from: (tabela: string) => {
      const dados =
        tabela === 'fazendas'
          ? [{ id: 'fazenda-1', nome: 'Fazenda' }]
          : tabela === 'categorias_sistema'
            ? [{ id: 'c1', nome: 'Angus' }]
            : [];
      const q: Record<string, unknown> = {
        maybeSingle: () => Promise.resolve({ data: null, error: null }),
        insert: () => {
          gravados.push(tabela);
          return Promise.resolve({ data: null, error: null });
        },
        then: (ok: (v: unknown) => unknown) =>
          Promise.resolve({ data: dados, error: null }).then(ok),
      };
      for (const m of ['select', 'eq', 'neq', 'is', 'in', 'order', 'limit', 'ilike', 'not', 'or']) {
        q[m] = () => q;
      }
      q.range = () => q;
      return q;
    },
  },
}));
vi.mock('../Layout/SidePanel', () => ({
  SidePanel: ({
    children,
    isOpen,
    onSubmit,
  }: {
    children: React.ReactNode;
    isOpen: boolean;
    onSubmit: (e: React.FormEvent) => void;
  }) =>
    isOpen ? (
      <form noValidate onSubmit={onSubmit}>
        {children}
        <button type="submit">Salvar</button>
      </form>
    ) : null,
}));
vi.mock('./SearchableSelect', () => ({
  SearchableSelect: ({
    value,
    onChange,
    options,
  }: {
    value: string;
    onChange: (v: string) => void;
    options?: { value: string; label: string }[];
  }) => (
    <select data-testid="escolha" value={value || ''} onChange={(e) => onChange(e.target.value)}>
      {options?.map((o) => (
        <option key={o.value} value={o.value}>
          {o.label}
        </option>
      ))}
    </select>
  ),
}));

const escolher = async (valor: string) => {
  const achar = () =>
    (screen.getAllByTestId('escolha') as HTMLSelectElement[]).find((s) =>
      [...s.options].some((o) => o.value === valor)
    );
  await waitFor(() => expect(achar()).toBeTruthy());
  fireEvent.change(achar()!, { target: { value: valor } });
};

describe('cadastro de animal da tropa', () => {
  const salvar = vi.fn();
  beforeEach(() => {
    salvar.mockReset();
    gravados.length = 0;
    conta.tenant = undefined;
  });
  const abrir = (initialData?: Record<string, unknown>) =>
    render(
      <AnimalForm isOpen onClose={() => undefined} onSubmit={salvar} initialData={initialData} />
    );

  it('pede nome no lugar do brinco, dispensa peso e lote, e grava tipo e função', async () => {
    abrir();
    expect(screen.queryByText('Brinco Visual (Manejo)')).toBeNull();
    fireEvent.change(screen.getByLabelText(/Nome do Animal/), { target: { value: 'Estrela' } });
    fireEvent.click(screen.getByRole('radio', { name: 'Burro ou mula' }));
    fireEvent.click(screen.getByText('Fêmea'));
    fireEvent.change(screen.getByTitle('Idade em Meses'), { target: { value: '60' } });
    await escolher('Sem raça definida');
    await escolher('fazenda-1');
    fireEvent.change(screen.getByLabelText('Função'), { target: { value: 'Lida' } });
    fireEvent.change(screen.getByLabelText('Peão responsável (opcional)'), {
      target: { value: 'Zé' },
    });
    fireEvent.click(screen.getByRole('button', { name: 'Salvar' }));
    await waitFor(() => expect(salvar).toHaveBeenCalled());
    expect(salvar.mock.calls[0][0]).toMatchObject({
      brinco: 'ESTRELA',
      nome: 'Estrela',
      especie_id: 'equino',
      aptidao_id: 'lida',
      tipo_id: 'muar',
      funcao: 'Lida',
      responsavel: 'Zé',
      categoria: 'Mula',
      categoria_manual: false,
    });
    // a raça escolhida não vai para a lista de raças do gado
    expect(gravados).toEqual([]);
  });

  it('com o Haras pergunta onde o cavalo fica, e a função Reprodução já sugere a Criação', () => {
    const { unmount } = abrir();
    expect(screen.queryByLabelText('Fica em')).toBeNull();
    unmount();
    conta.tenant = { plan_details: { modules: null, modulos_adicionais: ['Haras'] } };
    abrir();
    const fica = () => screen.getByLabelText('Fica em') as HTMLSelectElement;
    // vazio: o banco põe a cria junto da mãe
    expect(fica().value).toBe('');
    fireEvent.change(screen.getByLabelText('Função'), { target: { value: 'Reprodução' } });
    expect(fica().value).toBe('criacao');
    fireEvent.change(fica(), { target: { value: 'lida' } });
    expect(fica().value).toBe('lida');
  });

  it('sem nome e sem marca não salva', async () => {
    abrir();
    await escolher('Quarto de Milha');
    await escolher('fazenda-1');
    fireEvent.click(screen.getByRole('button', { name: 'Salvar' }));
    await new Promise((r) => {
      setTimeout(r, 50);
    });
    expect(salvar).not.toHaveBeenCalled();
  });

  it('a lista de raças é da tropa, sem as do gado', async () => {
    abrir();
    await escolher('Mangalarga Marchador');
    expect(document.querySelector('option[value="Angus"]')).toBeNull();
  });

  it('ao editar quem não tem marca, trocar o nome troca a identificação', async () => {
    abrir({
      id: 'a1',
      nome: 'Estrela',
      brinco: 'ESTRELA',
      especie_id: 'equino',
      tipo_id: 'cavalo',
      sexo: 'F',
      raca: 'Crioulo',
      fazenda_id: 'fazenda-1',
      status: 'ATIVO',
      data_nascimento: '2018-01-10',
      data_entrada: '2020-01-10',
    });
    await waitFor(() => expect(screen.getByLabelText(/Marca ou número/)).toHaveValue(''));
    fireEvent.change(screen.getByLabelText(/Nome do Animal/), { target: { value: 'Lua' } });
    fireEvent.click(screen.getByRole('button', { name: 'Salvar' }));
    await waitFor(() => expect(salvar).toHaveBeenCalled());
    expect(salvar.mock.calls[0][0]).toMatchObject({ brinco: 'LUA', categoria: 'Égua' });
  });

  it.each([
    ['ganha nome', 'Estrela', 'ESTRELA'],
    ['continua sem nome', '', 'CRIA-AURORA-26'],
  ])('potro com código do parto que %s', async (_caso, nome, brinco) => {
    abrir({
      id: 'a1',
      nome: '',
      brinco: 'CRIA-AURORA-26',
      especie_id: 'equino',
      tipo_id: 'cavalo',
      sexo: 'F',
      raca: 'Crioulo',
      fazenda_id: 'fazenda-1',
      status: 'ATIVO',
      data_nascimento: '2018-01-10',
      data_entrada: '2020-01-10',
    });
    await waitFor(() => expect(screen.getByLabelText(/Marca ou número/)).toHaveValue(''));
    fireEvent.change(screen.getByLabelText(/Nome do Animal/), { target: { value: nome } });
    fireEvent.click(screen.getByRole('button', { name: 'Salvar' }));
    await waitFor(() => expect(salvar).toHaveBeenCalled());
    expect(salvar.mock.calls[0][0]).toMatchObject({ brinco });
  });
});
