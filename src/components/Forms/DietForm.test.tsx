import { fireEvent, render, screen } from '@testing-library/react';
import '@testing-library/jest-dom';
import { describe, expect, it, vi } from 'vitest';
import { DietForm } from './DietForm';

vi.mock('../../hooks/useNutricaoParametros', () => ({
  useNutricaoParametros: () => ({
    disponivel: false,
    limites: { ureiaMaxPctMs: 1, fdnMinPctMs: 20, volumosoMinPctMs: 10, diasAdaptacao: 14 },
    exigencias: [],
    exigirMotivoRepetido: false,
  }),
}));
vi.mock('./ConsumptionCart', () => ({ ConsumptionCart: () => <div data-testid="carrinho" /> }));
const erro = vi.hoisted(() => vi.fn());
vi.mock('react-hot-toast', () => ({ default: Object.assign(vi.fn(), { error: erro }) }));

const linha = (extra = {}) => ({
  id: Math.random().toString(),
  produto_id: 'p1',
  nome: 'Milho',
  quantidade: 100,
  unidade: 'kg',
  custo_medio: 1.5,
  deposito_id: '',
  ...extra,
});
const vazia = () => linha({ produto_id: '', nome: '', quantidade: 0, custo_medio: 0 });
const dieta = (ingredientes: any[]) => ({
  nome: 'ZZ Dieta',
  tipo: 'Total Mix',
  percentual_ms: 50,
  consumo_esperado: 2.5,
  ingredientes,
});
const abrir = (ingredientes: any[]) => {
  erro.mockClear();
  const onSubmit = vi.fn();
  render(
    <DietForm
      isOpen
      actionId={1}
      onClose={vi.fn()}
      onSubmit={onSubmit}
      initialData={dieta(ingredientes)}
    />
  );
  fireEvent.click(screen.getByText('Atualizar Dieta'));
  return onSubmit;
};

describe('DietForm: salvar com linha de ingrediente vazia (VIVO-06)', () => {
  it('descarta a linha em branco e salva', () => {
    const onSubmit = abrir([linha(), vazia()]);
    expect(onSubmit).toHaveBeenCalledTimes(1);
    expect(onSubmit.mock.calls[0][0].ingredientes).toHaveLength(1);
    expect(erro).not.toHaveBeenCalled();
  });

  it('linha com produto e sem quantidade não salva e diz qual é, na etapa dos ingredientes', () => {
    const onSubmit = abrir([linha(), linha({ nome: 'Núcleo', quantidade: 0 })]);
    expect(onSubmit).not.toHaveBeenCalled();
    expect(erro).toHaveBeenCalledWith('Informe a quantidade de "Núcleo".');
    expect(screen.getByTestId('carrinho')).toBeInTheDocument();
  });

  it('só linhas em branco: pede ao menos um ingrediente', () => {
    const onSubmit = abrir([vazia()]);
    expect(onSubmit).not.toHaveBeenCalled();
    expect(erro).toHaveBeenCalledWith('Adicione pelo menos um ingrediente à dieta.');
  });
});
