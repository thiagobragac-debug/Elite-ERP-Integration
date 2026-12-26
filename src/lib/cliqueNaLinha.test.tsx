import { createPortal } from 'react-dom';
import { fireEvent, render, screen } from '@testing-library/react';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { ModernTable } from '../components/DataTable/ModernTable';
import { cliqueNaLinha } from './cliqueNaLinha';

const dados = [{ id: 1, nome: 'ZZ0001' }];
const colunas = [{ header: 'Brinco', accessor: 'nome' as const }];

const montar = (botoes: string[], extra = {}) => {
  const acao = vi.fn();
  render(
    <ModernTable
      data={dados}
      columns={colunas}
      actions={() =>
        botoes.map((b) => (
          <button key={b} title={b} onClick={() => acao(b)}>
            x
          </button>
        ))
      }
      {...extra}
    />
  );
  return acao;
};

describe('clicar na linha abre o registro', () => {
  afterEach(() => vi.restoreAllMocks());

  it.each([
    [['Manejo', 'Editar', 'Dossiê', 'Excluir'], 'Dossiê'],
    [['Histórico', 'Editar', 'Excluir'], 'Editar'],
    [['Visualizar Detalhes', 'Editar dados do romaneio'], 'Visualizar Detalhes'],
    [['Histórico', 'Excluir'], 'Histórico'],
  ])('%j aciona %s, uma vez só', (botoes, esperado) => {
    const acao = montar(botoes);
    fireEvent.click(screen.getByText('ZZ0001'));
    expect(acao.mock.calls).toEqual([[esperado]]);
  });

  it('linha só com ações que gravam não responde nem mostra a mãozinha', () => {
    const acao = montar(['Aprovar', 'Rejeitar', 'Excluir', 'Dar baixa', 'Verificar']);
    const celula = screen.getByText('ZZ0001');
    fireEvent.mouseOver(celula);
    fireEvent.click(celula);
    expect(acao).not.toHaveBeenCalled();
    expect(celula.closest('tr')).not.toHaveAttribute('data-abre');
  });

  it('a mãozinha aparece na linha que abre', () => {
    montar(['Editar']);
    fireEvent.mouseOver(screen.getByText('ZZ0001'));
    expect(screen.getByText('ZZ0001').closest('tr')).toHaveAttribute('data-abre');
  });

  it('o botão da linha faz só o que ele diz, e o título da coluna não abre nada', () => {
    const acao = montar(['Editar', 'Excluir']);
    fireEvent.click(screen.getByTitle('Excluir'));
    fireEvent.click(screen.getByText('Brinco'));
    expect(acao.mock.calls).toEqual([['Excluir']]);
  });

  it('marcar a caixa seleciona, sem abrir', () => {
    const marcar = vi.fn();
    const acao = montar(['Editar'], { selectable: true, onSelectionChange: marcar });
    fireEvent.click(screen.getAllByRole('checkbox')[1]);
    expect(marcar).toHaveBeenCalledWith([1]);
    expect(acao).not.toHaveBeenCalled();
  });

  it('quem está copiando um texto da linha não abre o registro', () => {
    const acao = montar(['Editar']);
    vi.spyOn(window, 'getSelection').mockReturnValue({ toString: () => 'ZZ00' } as Selection);
    fireEvent.click(screen.getByText('ZZ0001'));
    expect(acao).not.toHaveBeenCalled();
  });

  it('com onRowClick próprio, só ele responde', () => {
    const proprio = vi.fn();
    const acao = montar(['Editar'], { onRowClick: proprio });
    fireEvent.click(screen.getByText('ZZ0001'));
    expect(proprio).toHaveBeenCalledTimes(1);
    expect(acao).not.toHaveBeenCalled();
  });

  it('vale para tabela escrita à mão, e a janela aberta de dentro da linha não conta', () => {
    const editar = vi.fn();
    render(
      <table {...cliqueNaLinha}>
        <tbody>
          <tr>
            <td>
              Fulano{createPortal(<p>janela</p>, document.body)}
              <button aria-label="Editar Fulano" onClick={editar} />
            </td>
          </tr>
        </tbody>
      </table>
    );
    fireEvent.click(screen.getByText('janela'));
    expect(editar).not.toHaveBeenCalled();
    fireEvent.click(screen.getByText(/Fulano/));
    expect(editar).toHaveBeenCalledTimes(1);
  });
});
