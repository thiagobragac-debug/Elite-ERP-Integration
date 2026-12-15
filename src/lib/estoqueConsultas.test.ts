import { describe, expect, it } from 'vitest';
import { traduzErroEstoque } from './estoqueErros';
import {
  acoesRequisicao,
  folhaContagemHtml,
  montarAlertasEstoque,
  qtdPorEmbalagem,
  remessaTerceirosFaltando,
  rotuloTipoKardex,
  sinalKardex,
  situacaoLote,
  sugestaoRemessaTerceiros,
  totaisPosicao,
  validaDepositoTerceiros,
} from './estoqueConsultas';

describe('totaisPosicao', () => {
  it('conta itens e depósitos distintos e soma o valor', () => {
    const t = totaisPosicao([
      { produto_id: 'a', deposito_id: 'x', valor: 10.1 },
      { produto_id: 'a', deposito_id: 'y', valor: 20.2 },
      { produto_id: 'b', deposito_id: 'x', valor: 5 },
    ]);
    expect(t).toEqual({ itens: 2, depositos: 2, valor: 35.3 });
  });
  it('lista vazia dá zeros', () => {
    expect(totaisPosicao([])).toEqual({ itens: 0, depositos: 0, valor: 0 });
  });
});

describe('kardex', () => {
  it('rotula e dá o sinal do movimento', () => {
    expect(rotuloTipoKardex('SALDO_ANTERIOR')).toBe('Saldo anterior');
    expect(rotuloTipoKardex('TRANSFERENCIA')).toBe('Transferencia');
    expect(rotuloTipoKardex(null)).toBe('—');
    expect(sinalKardex('ENTRADA')).toBe(1);
    expect(sinalKardex('CONSUMO')).toBe(-1);
    expect(sinalKardex('SALDO_ANTERIOR')).toBe(0);
  });
});

describe('situacaoLote', () => {
  it('classifica pela validade', () => {
    expect(situacaoLote(null)).toBe('sem_validade');
    expect(situacaoLote(-1)).toBe('vencido');
    expect(situacaoLote(0)).toBe('vence_logo');
    expect(situacaoLote(30)).toBe('vence_logo');
    expect(situacaoLote(31)).toBe('ok');
    expect(situacaoLote(45, 60)).toBe('vence_logo');
  });
});

describe('montarAlertasEstoque', () => {
  it('sem pendência não mostra nada', () => {
    expect(montarAlertasEstoque({})).toEqual([]);
  });
  it('ordena do mais grave e não conta vencido duas vezes em "a vencer"', () => {
    const a = montarAlertasEstoque({
      itensVencidos: 2,
      itensAVencer: 5,
      itensRuptura: 1,
      diasAlerta: 45,
      inventariosAguardando: 1,
      transferenciasEmTransito: 3,
      requisicoesAbertas: 1,
    });
    expect(a.map((x) => x.chave)).toEqual([
      'vencidos',
      'ruptura',
      'a_vencer',
      'inventario',
      'transito',
      'requisicoes',
    ]);
    expect(a[0].texto).toBe('2 itens com lote vencido');
    expect(a[1].texto).toBe('1 item abaixo do mínimo');
    expect(a[2].texto).toBe('3 itens vencem em até 45 dias');
  });
  it('só vencidos: não gera "a vencer" negativo', () => {
    const a = montarAlertasEstoque({ itensVencidos: 2, itensAVencer: 2 });
    expect(a.map((x) => x.chave)).toEqual(['vencidos']);
  });
});

describe('qtdPorEmbalagem', () => {
  it('multiplica embalagens pelo fator', () => {
    expect(qtdPorEmbalagem('3', 12)).toBe(36);
    expect(qtdPorEmbalagem('2,5', 4)).toBe(10);
    expect(qtdPorEmbalagem(1, 0.0333)).toBe(0.0333);
  });
  it('recusa valores inválidos', () => {
    expect(qtdPorEmbalagem('', 12)).toBeNull();
    expect(qtdPorEmbalagem('-1', 12)).toBeNull();
    expect(qtdPorEmbalagem('3', 0)).toBeNull();
  });
});

describe('folhaContagemHtml', () => {
  const cab = { deposito: 'Galpão <1>', categoria: 'Vacinas', data: '15/12/2026' };
  it('escapa HTML, ordena por nome e não imprime saldo', () => {
    const h = folhaContagemHtml(cab, [
      { nome: 'Zeta', unidade: 'UN', lote: 'L2', validade: '2027-01-31' },
      { nome: 'Alfa "x"', unidade: 'ML', lote: 'GERAL', validade: null },
    ]);
    expect(h).toContain('Galpão &#60;1&#62;');
    expect(h).toContain('Alfa &#34;x&#34;');
    expect(h.indexOf('Alfa')).toBeLessThan(h.indexOf('Zeta'));
    expect(h).toContain('31/01/2027');
    expect(h).toContain('Sem validade');
    expect(h.toLowerCase()).not.toContain('saldo do sistema:');
  });
});

describe('acoesRequisicao', () => {
  it('espelha write em create', () => {
    expect(acoesRequisicao(['read', 'write']).sort()).toEqual(['create', 'read', 'write']);
    expect(acoesRequisicao(['read'])).toEqual(['read']);
    expect(acoesRequisicao(['read', 'create'])).toEqual(['read']);
  });
});

describe('estoque de terceiros (EST-29)', () => {
  it('sugere o texto da remessa com ou sem dono', () => {
    expect(sugestaoRemessaTerceiros(' João ')).toBe('Remessa de terceiros: João (NF ');
    expect(sugestaoRemessaTerceiros(null)).toBe('Remessa de terceiros: ');
  });
  it('exige proprietário só quando é de terceiros', () => {
    expect(validaDepositoTerceiros(true, '  ')).toMatch(/Informe de quem/);
    expect(validaDepositoTerceiros(true, 'João')).toBeNull();
    expect(validaDepositoTerceiros(false, '')).toBeNull();
  });
  it('exige a remessa só em depósito de terceiros', () => {
    expect(remessaTerceirosFaltando(true, '')).toBe(true);
    expect(remessaTerceirosFaltando(true, 'NF 10')).toBe(false);
    expect(remessaTerceirosFaltando(false, '')).toBe(false);
  });
});

describe('traduzErroEstoque (terceiros)', () => {
  it('devolve só a frase dos códigos novos', () => {
    expect(traduzErroEstoque('P0001: REMESSA_OBRIGATORIA: diga a remessa.')).toBe(
      'diga a remessa.'
    );
    expect(traduzErroEstoque('TRANSFERENCIA_TERCEIROS: não transfira.')).toBe('não transfira.');
    expect(traduzErroEstoque('PROPRIETARIO_OBRIGATORIO: informe o dono.')).toBe('informe o dono.');
    expect(traduzErroEstoque('DEPOSITO_COM_MOVIMENTO: crie outro.')).toBe('crie outro.');
  });
});
