import React from 'react';
import { render, screen, fireEvent, waitFor } from '@testing-library/react';
import '@testing-library/jest-dom';
import { vi } from 'vitest';
import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { LCDPRTerceiros } from './LCDPRTerceiros';

const inserir = vi.fn().mockResolvedValue({ error: null });

vi.mock('../../../lib/supabase', () => ({
  supabase: {
    from: vi.fn(() => ({
      insert: (...a: unknown[]) => inserir(...a),
      update: () => ({ eq: () => ({ eq: () => Promise.resolve({ error: null }) }) }),
      delete: () => ({ eq: () => ({ eq: () => Promise.resolve({ error: null }) }) }),
    })),
  },
}));

vi.mock('../../../contexts/ConfirmContext', () => ({
  useConfirm: () => ({ confirm: vi.fn().mockResolvedValue(true) }),
}));

vi.mock('react-hot-toast', () => ({
  default: Object.assign(vi.fn(), { success: vi.fn(), error: vi.fn() }),
}));

vi.mock('../../../components/Layout/SidePanel', () => ({
  SidePanel: ({ isOpen, children, onSubmit, title }: any) =>
    isOpen ? (
      <div data-testid="side-panel">
        <h2>{title}</h2>
        <form
          onSubmit={(e) => {
            e.preventDefault();
            onSubmit(e);
          }}
        >
          {children}
          <button type="submit">Salvar</button>
        </form>
      </div>
    ) : null,
}));

const CPF = '529.982.247-25';
const CPF2 = '111.444.777-35';

const fazendas = [
  { id: 'f1', nome: 'Fazenda A', tipo_exploracao: 2, participacao_pct: 40 },
  { id: 'f2', nome: 'Fazenda B', tipo_exploracao: 1, participacao_pct: 100 },
];
const terceiros = [
  {
    id: 't1',
    tenant_id: 'ten',
    fazenda_id: 'f1',
    tipo_contraparte: 1,
    cpf_cnpj: '52998224725',
    nome: 'Condômino Um',
    percentual: 50,
  },
];

const montar = () => {
  const client = new QueryClient({ defaultOptions: { queries: { retry: false } } });
  return render(
    <QueryClientProvider client={client}>
      <LCDPRTerceiros tenantId="ten" fazendas={fazendas} terceiros={terceiros} />
    </QueryClientProvider>
  );
};

const preencher = (nome: string, doc: string, perc: string) => {
  fireEvent.change(screen.getByTestId('terceiro-nome'), { target: { value: nome } });
  fireEvent.change(screen.getByTestId('terceiro-doc'), { target: { value: doc } });
  fireEvent.change(screen.getByTestId('terceiro-percentual'), { target: { value: perc } });
};

describe('LCDPRTerceiros', () => {
  beforeEach(() => inserir.mockClear());

  it('lista só os terceiros do imóvel selecionado e resume as participações', () => {
    montar();
    expect(screen.getByText('Condômino Um')).toBeInTheDocument();
    expect(screen.getByText('529.982.247-25')).toBeInTheDocument();
    const resumo = screen.getByTestId('terceiros-resumo');
    expect(resumo).toHaveTextContent('Declarante: 40,00%');
    expect(resumo).toHaveTextContent('Terceiros: 50,00%');
    expect(resumo).toHaveTextContent('Total: 90,00%');

    fireEvent.change(screen.getByTestId('terceiros-fazenda'), { target: { value: 'f2' } });
    expect(screen.queryByText('Condômino Um')).not.toBeInTheDocument();
    expect(screen.getByText(/Nenhum terceiro neste imóvel/)).toBeInTheDocument();
  });

  it('bloqueia CPF inválido e soma acima de 100% sem gravar', async () => {
    montar();
    fireEvent.click(screen.getByText('Novo terceiro'));
    preencher('Novo', '123.456.789-00', '60');
    fireEvent.click(screen.getByText('Salvar'));
    expect(await screen.findByTestId('erro-cpf_cnpj')).toHaveTextContent(/CPF inválido/);
    expect(screen.getByTestId('erro-percentual')).toHaveTextContent(/restam 50%/);
    expect(inserir).not.toHaveBeenCalled();
  });

  it('bloqueia documento repetido no mesmo imóvel', async () => {
    montar();
    fireEvent.click(screen.getByText('Novo terceiro'));
    preencher('Repetido', CPF, '10');
    fireEvent.click(screen.getByText('Salvar'));
    expect(await screen.findByTestId('erro-cpf_cnpj')).toHaveTextContent(/já está cadastrado/);
    expect(inserir).not.toHaveBeenCalled();
  });

  it('grava um terceiro válido com documento só em dígitos e percentual numérico', async () => {
    montar();
    fireEvent.click(screen.getByText('Novo terceiro'));
    preencher('  Maria  ', CPF2, '50');
    fireEvent.click(screen.getByText('Salvar'));
    await waitFor(() => expect(inserir).toHaveBeenCalledTimes(1));
    expect(inserir).toHaveBeenCalledWith([
      {
        tipo_contraparte: 1,
        cpf_cnpj: '11144477735',
        nome: 'Maria',
        percentual: 50,
        tenant_id: 'ten',
        fazenda_id: 'f1',
      },
    ]);
    await waitFor(() => expect(screen.queryByTestId('side-panel')).not.toBeInTheDocument());
  });
});
