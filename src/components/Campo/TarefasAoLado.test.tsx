import '@testing-library/jest-dom';
import { act, fireEvent, render, screen, waitFor } from '@testing-library/react';
import { MemoryRouter, useLocation } from 'react-router-dom';
import { beforeEach, describe, expect, it, vi } from 'vitest';
import { useCampoNoAparelho } from '../../hooks/useCampoNoAparelho';
import { guardarEntrada } from '../../lib/entradaDoAparelho';
import { TarefasAoLado } from './TarefasAoLado';

const m = vi.hoisted(() => ({ confirm: vi.fn(async () => false) }));
vi.mock('../../contexts/ConfirmContext', () => ({ useConfirm: () => ({ confirm: m.confirm }) }));
vi.mock('../../contexts/TenantContext', () => ({ useTenantCore: () => ({ tenant: null }) }));
vi.mock('../../hooks/usePermissions', () => ({ usePermissions: () => ({ can: () => true }) }));

const Onde = () => {
  const { pathname, search } = useLocation();
  const { soCampo, aoLado } = useCampoNoAparelho();
  return <output>{`${pathname}${search} ${soCampo} ${aoLado}`}</output>;
};
const abrir = (rota: string) =>
  render(
    <MemoryRouter initialEntries={[rota]}>
      <TarefasAoLado />
      <div className="campo">
        <input aria-label="Peso" />
      </div>
      <Onde />
    </MemoryRouter>
  );
const aparelho = (deMao: boolean, largura: number) =>
  vi.spyOn(window, 'matchMedia').mockImplementation(
    (q: string) =>
      ({
        matches: q.includes('coarse') ? deMao : largura >= Number(/\d+/.exec(q)?.[0]),
        addEventListener: () => {},
        removeEventListener: () => {},
      }) as unknown as MediaQueryList
  );

describe('Campo no celular e no tablet', () => {
  beforeEach(() => {
    vi.restoreAllMocks();
    localStorage.clear();
    m.confirm.mockReset().mockResolvedValue(false);
  });

  it.each([
    [true, 375, '/rebanho/campo?tarefa=pesar', 'true false'],
    [true, 1180, '/rebanho/campo?tarefa=pesar', 'true true'],
    [true, 1180, '/rebanho/campo', 'true false'],
    [true, 1180, '/rebanho/campo?tarefa=mover', 'true true'],
    [true, 1180, '/frota/campo?tarefa=abastecer', 'true true'],
    [true, 375, '/painel', 'false false'],
    // janela estreita ou larga no computador: a tela de sempre
    [false, 375, '/rebanho/campo', 'false false'],
    [false, 1366, '/rebanho/campo?tarefa=pesar', 'false false'],
  ])('toque %s, %i px, %s → %s', (deMao, largura, rota, esperado) => {
    aparelho(deMao, largura);
    abrir(rota);
    expect(screen.getByRole('status')).toHaveTextContent(`${rota} ${esperado}`);
  });

  it('computador que usa só o Campo: tela inteira, até pedir o sistema completo', () => {
    aparelho(false, 1366);
    guardarEntrada('campo');
    abrir('/rebanho/campo?tarefa=trato');
    expect(screen.getByRole('status')).toHaveTextContent('true true');
    act(() => guardarEntrada('completo'));
    expect(screen.getByRole('status')).toHaveTextContent('false false');
  });

  it('sem nada preenchido, troca de tarefa direto', async () => {
    abrir('/rebanho/campo?tarefa=pesar');
    expect(screen.getByRole('link', { name: 'Pesar' })).toHaveAttribute('aria-current', 'page');
    fireEvent.click(screen.getByRole('link', { name: 'Cocho' }));
    await waitFor(() => expect(screen.getByRole('status')).toHaveTextContent('tarefa=cocho'));
    expect(m.confirm).not.toHaveBeenCalled();
  });

  it('com algo digitado, pergunta antes de trocar', async () => {
    abrir('/rebanho/campo?tarefa=pesar');
    fireEvent.input(screen.getByLabelText('Peso'), { target: { value: '348' } });
    fireEvent.click(screen.getByRole('link', { name: 'Cocho' }));
    await act(async () => {});
    expect(m.confirm).toHaveBeenCalledTimes(1);
    expect(screen.getByRole('status')).toHaveTextContent('tarefa=pesar');
    m.confirm.mockResolvedValue(true);
    fireEvent.click(screen.getByRole('link', { name: 'Cocho' }));
    await waitFor(() => expect(screen.getByRole('status')).toHaveTextContent('tarefa=cocho'));
  });
});
