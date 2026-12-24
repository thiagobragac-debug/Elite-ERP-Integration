import { beforeEach, describe, expect, it, vi } from 'vitest';

const rpc = vi.fn();
vi.mock('./supabase', () => ({ supabase: { rpc: (...a: unknown[]) => rpc(...a), from: vi.fn() } }));

import { itensNaoConvertidos } from './contratoEntrega';
import { salvarMovimentacao } from './movimentacaoEstoque';
import { traduzErroEstoque } from './estoqueErros';
import {
  origemDoTitulo,
  rotaDaOrigem,
  temOrigem,
  traduzirErroFinanceiro,
} from '../pages/Finance/titulos';
import { avisoRetencao, resumoAbatimento } from '../pages/Purchasing/utils/devolucao';

const limpo = (s: string | null) => String(s).replace(/\u00a0/g, ' ');

describe('FIN-06: toda origem é reconhecida e tem tela para abrir', () => {
  it.each(['sanidade', 'reforma_pasto', 'entrada_estoque', 'venda_maquina', 'indenizacao'])(
    '%s',
    (origem_modulo) => {
      expect(temOrigem({ origem_modulo })).toBe(true);
      expect(origemDoTitulo({ origem_modulo })).not.toBe('Lançamento manual');
      expect(rotaDaOrigem({ origem_modulo })).toMatch(/^\//);
    }
  );
  it('título sem origem segue manual', () => {
    expect(temOrigem({ origem_modulo: null })).toBe(false);
    expect(rotaDaOrigem({})).toBeNull();
  });
  it('estorno de linha com vários títulos mostra só a frase', () => {
    expect(
      traduzirErroFinanceiro({ message: 'CONCILIADO_COM_OUTROS: desfaça na conciliação.' })
    ).toBe('desfaça na conciliação.');
  });
});

describe('CMP-01 e CMP-03: para onde foi o valor devolvido', () => {
  it('soma o que foi descontado de mês fechado e mostra o imposto', () => {
    expect(limpo(resumoAbatimento({ abatido: 400, credito: 0, retencao_abatida: 6 }))).toBe(
      'R$ 400,00 abatidos do que se devia (R$ 6,00 de imposto retido).'
    );
    expect(limpo(resumoAbatimento({ abatido: 0, credito: 700, compensado: 700 }))).toBe(
      'R$ 700,00 abatidos do que se devia.'
    );
    expect(limpo(resumoAbatimento({ abatido: 0, credito: 700, compensado: 500 }))).toBe(
      'R$ 500,00 abatidos do que se devia e R$ 200,00 de crédito com o fornecedor.'
    );
    expect(limpo(resumoAbatimento({ abatido: 0, credito: 200 }))).toBe(
      'R$ 200,00 de crédito com o fornecedor.'
    );
  });
  it('avisa quando a guia já foi recolhida', () => {
    expect(avisoRetencao({ retencao_nao_abatida: 0 })).toBeNull();
    expect(limpo(avisoRetencao({ retencao_nao_abatida: 15 }))).toContain('R$ 15,00');
  });
});

describe('ROM-01: entrega que não converte é apontada', () => {
  it('soma por unidade e ignora o que converte', () => {
    expect(
      itensNaoConvertidos(
        [
          { quantidade: 10, unidade: '@', base_peso: 'CARCACA' },
          { quantidade: 150, unidade: 'kg', base_peso: 'CARCACA' },
          { quantidade: 20, unidade: 'cab' },
          { quantidade: 5, unidade: 'cab' },
          { quantidade: 9000, unidade: 'kg', base_peso: 'VIVO' },
        ],
        '@'
      )
    ).toEqual([
      { unidade: 'cab', vivo: false, quantidade: 25 },
      { unidade: 'kg', vivo: true, quantidade: 9000 },
    ]);
  });
});

describe('EST-06: entrada de estoque com conta a pagar', () => {
  const payloads = [{ produto_id: 'p', tipo: 'ENTRADA', fazenda_id: 'f' }];
  const conta = {
    fornecedor_id: 'x',
    vencimento: '2027-01-10',
    metodo: 'PIX',
    documento: null,
    conta_bancaria_id: null,
  };
  const compra = { tipo: 'in', motivo: 'Compra sem NF', conta_pagar: conta };
  beforeEach(() => rpc.mockReset());

  it('grava entrada e conta numa chamada só', async () => {
    rpc.mockResolvedValue({ data: { success: true, valor: 300, conta_pagar_id: 'c' } });
    expect(limpo(await salvarMovimentacao(compra, payloads))).toContain(
      'conta a pagar de R$ 300,00'
    );
    expect(rpc).toHaveBeenCalledTimes(1);
    expect(rpc).toHaveBeenCalledWith('registrar_entrada_com_conta', { payloads, p_conta: conta });
  });
  it('doação nunca gera conta, mesmo que os dados tenham ficado no formulário', async () => {
    rpc.mockResolvedValue({ data: { success: true, itens: [] } });
    await salvarMovimentacao({ ...compra, motivo: 'Doação' }, payloads);
    expect(rpc).toHaveBeenCalledWith('registrar_movimentacoes_estoque', { payloads });
  });
  it('pagamento recusado mantém a entrada e diz por quê', async () => {
    rpc.mockResolvedValue({
      data: { success: true, valor: 300, baixa_falhou: 'APROVACAO_PENDENTE: aguarda aprovação.' },
    });
    const m = await salvarMovimentacao(
      { ...compra, conta_pagar: { ...conta, conta_bancaria_id: 'b' } },
      payloads
    );
    expect(m).toMatch(/ficou em aberto.*: aguarda aprovação\.$/);
  });
  it('erro do servidor não vira sucesso', async () => {
    rpc.mockResolvedValue({ data: { success: false, error: 'Informe o fornecedor da compra.' } });
    await expect(salvarMovimentacao(compra, payloads)).rejects.toThrow('Informe o fornecedor');
  });
  it('estorno de entrada paga mostra a orientação', () => {
    expect(traduzErroEstoque('ENTRADA_PAGA: estorne o pagamento antes.')).toBe(
      'estorne o pagamento antes.'
    );
  });
});
