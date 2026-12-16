import { describe, expect, it } from 'vitest';
import {
  agruparRemanejamentos,
  ajustarParaJejum,
  destinoPorFaixa,
  erroSanitario,
  faixaValida,
  faixasSobrepostas,
  gmdDoPar,
  montarItensSanitarios,
  pesoEquivalenteJejum,
  resumirOperacoes,
  SANITARIO_VAZIO,
  textoOperacao,
  validarSessaoCurral,
  type FaixaApartacao,
  type ResultadoOperacao,
} from './curral';

describe('equivalente em jejum (REB-34)', () => {
  it('peso cheio perde a quebra; peso em jejum não muda', () => {
    expect(pesoEquivalenteJejum(500, false, 4)).toBeCloseTo(480, 6);
    expect(pesoEquivalenteJejum(500, true, 4)).toBe(500);
    expect(pesoEquivalenteJejum(500, false, 0)).toBe(500);
  });

  it('par homogêneo não é ajustado; par misto converte só o peso cheio', () => {
    const cheios = ajustarParaJejum({
      pesoAtual: 450,
      jejumAtual: false,
      pesoAnterior: 400,
      jejumAnterior: false,
    });
    expect(cheios).toEqual({ pesoAtual: 450, pesoAnterior: 400, ajustado: false });

    const misto = ajustarParaJejum(
      { pesoAtual: 440, jejumAtual: true, pesoAnterior: 400, jejumAnterior: false },
      4
    );
    expect(misto.ajustado).toBe(true);
    expect(misto.pesoAtual).toBe(440);
    expect(misto.pesoAnterior).toBeCloseTo(384, 6);
  });

  it('GMD do par misto usa o equivalente em jejum e marca "ajustado"', () => {
    // cheio 400 (01/01) → jejum 440 (31/01, 30 dias): sem ajuste = 1,333; com ajuste (384) = 1,867
    const r = gmdDoPar(
      {
        pesoAtual: 440,
        jejumAtual: true,
        pesoAnterior: 400,
        jejumAnterior: false,
        dataAtual: '2026-01-31',
        dataAnterior: '2026-01-01',
      },
      4
    );
    expect(r.ajustado).toBe(true);
    expect(r.gmd).toBeCloseTo((440 - 384) / 30, 5);
  });

  it('sem GMD (intervalo curto) não marca ajustado', () => {
    const r = gmdDoPar({
      pesoAtual: 440,
      jejumAtual: true,
      pesoAnterior: 400,
      jejumAnterior: false,
      dataAtual: '2026-01-05',
      dataAnterior: '2026-01-01',
    });
    expect(r).toEqual({ gmd: null, ajustado: false });
  });
});

const F = (min: string, max: string, loteId: string): FaixaApartacao => ({ min, max, loteId });

describe('apartação por faixa de peso (REB-35)', () => {
  const faixas = [F('', '330', 'fundo'), F('330', '380', 'meio'), F('380', '', 'cabeceira')];

  it('destino: min inclusive, max exclusivo', () => {
    expect(destinoPorFaixa(300, faixas)).toBe('fundo');
    expect(destinoPorFaixa(329.9, faixas)).toBe('fundo');
    expect(destinoPorFaixa(330, faixas)).toBe('meio');
    expect(destinoPorFaixa(379, faixas)).toBe('meio');
    expect(destinoPorFaixa(380, faixas)).toBe('cabeceira');
    expect(destinoPorFaixa(520, faixas)).toBe('cabeceira');
  });

  it('peso inválido ou sem faixa devolve null; faixa sem lote é ignorada', () => {
    expect(destinoPorFaixa(0, faixas)).toBeNull();
    expect(destinoPorFaixa(NaN, faixas)).toBeNull();
    expect(destinoPorFaixa(500, [F('', '330', 'fundo')])).toBeNull();
    expect(destinoPorFaixa(300, [F('', '330', '')])).toBeNull();
  });

  it('aceita vírgula decimal e usa no máximo 4 faixas', () => {
    expect(destinoPorFaixa(330.5, [F('330,5', '400', 'a')])).toBe('a');
    const cinco = [
      F('', '100', 'a'),
      F('100', '200', 'b'),
      F('200', '300', 'c'),
      F('300', '400', 'd'),
      F('400', '', 'e'),
    ];
    expect(destinoPorFaixa(450, cinco)).toBeNull();
  });

  it('valida a faixa: precisa de lote, de um limite e min < max', () => {
    expect(faixaValida(F('', '', 'a'))).toBe(false);
    expect(faixaValida(F('300', '200', 'a'))).toBe(false);
    expect(faixaValida(F('200', '300', ''))).toBe(false);
    expect(faixaValida(F('200', '', 'a'))).toBe(true);
  });

  it('detecta faixas sobrepostas', () => {
    expect(faixasSobrepostas(faixas)).toEqual([]);
    expect(faixasSobrepostas([F('', '350', 'a'), F('330', '', 'b')])).toEqual([[0, 1]]);
  });
});

describe('remanejamentos agrupados (REB-35)', () => {
  it('agrupa por origem e destino; ignora quem já está no destino ou não tem destino', () => {
    const g = agruparRemanejamentos([
      { animalId: '1', loteOrigemId: 'A', loteDestinoId: 'fundo' },
      { animalId: '2', loteOrigemId: 'A', loteDestinoId: 'fundo' },
      { animalId: '3', loteOrigemId: 'A', loteDestinoId: 'meio' },
      { animalId: '4', loteOrigemId: 'meio', loteDestinoId: 'meio' },
      { animalId: '5', loteOrigemId: 'A', loteDestinoId: null },
      { animalId: '6', loteOrigemId: null, loteDestinoId: 'meio' },
    ]);
    expect(g).toHaveLength(3);
    expect(g.find((x) => x.destinoLoteId === 'fundo')?.animalIds).toEqual(['1', '2']);
    expect(g.find((x) => x.destinoLoteId === 'meio' && x.origemLoteId === 'A')?.animalIds).toEqual([
      '3',
    ]);
    expect(g.find((x) => x.origemLoteId === null)?.animalIds).toEqual(['6']);
  });
});

describe('manejo sanitário único (REB-35)', () => {
  const ok = {
    ...SANITARIO_VAZIO,
    ativo: true,
    titulo: 'Vermifugação',
    produto_id: 'p1',
    produto: 'Ivermectina',
    dose: '5 ml',
  };

  it('exige título, produto, dose com número e frasco dentro da validade', () => {
    expect(erroSanitario(SANITARIO_VAZIO, '2026-01-01')).toBeNull();
    expect(erroSanitario({ ...ok, titulo: ' ' }, '2026-01-01')).toMatch(/título/);
    expect(erroSanitario({ ...ok, produto_id: '' }, '2026-01-01')).toMatch(/produto/);
    expect(erroSanitario({ ...ok, dose: 'meia' }, '2026-01-01')).toMatch(/dose/);
    expect(erroSanitario({ ...ok, validade_produto: '2025-12-31' }, '2026-01-01')).toMatch(
      /vencido/
    );
    expect(erroSanitario(ok, '2026-01-01')).toBeNull();
  });

  it('um item por fazenda; vários animais viram uma linha com animal_ids', () => {
    const r = montarItensSanitarios(
      ok,
      [
        { id: 'a1', fazenda_id: 'F1' },
        { id: 'a2', fazenda_id: 'F1' },
        { id: 'a3', fazenda_id: 'F2' },
        { id: 'a4' },
      ],
      '2026-01-01',
      'F1'
    );
    expect(r.map((x) => x.fazendaId).sort()).toEqual(['F1', 'F2']);
    const f1 = r.find((x) => x.fazendaId === 'F1')!;
    expect(f1.itens).toHaveLength(1);
    expect(f1.itens[0].animal_ids).toEqual(['a1', 'a2', 'a4']);
    const f2 = r.find((x) => x.fazendaId === 'F2')!;
    expect(f2.itens[0].animal_id).toBe('a3');
    expect(f2.itens[0].animal_ids).toBeUndefined();
  });
});

describe('resumo por operação (REB-35)', () => {
  const R = (
    chave: ResultadoOperacao['chave'],
    status: ResultadoOperacao['status'],
    total: number,
    entrou: number,
    mensagem?: string
  ): ResultadoOperacao => ({ chave, status, total, entrou, mensagem });

  it('soma o que entrou e o que ficou pendente, na ordem de gravação, sem as puladas', () => {
    const r = resumirOperacoes([
      R('REMANEJAMENTO', 'fila', 5, 5),
      R('PESAGENS', 'feito', 20, 20),
      R('CASTRACAO', 'pulado', 0, 0),
      R('SANITARIO', 'pendente', 20, 0, 'sem conexão'),
    ]);
    expect(r.operacoes.map((o) => o.chave)).toEqual(['PESAGENS', 'SANITARIO', 'REMANEJAMENTO']);
    expect(r.entrou).toBe(25);
    expect(r.pendentes).toBe(20);
    expect(r.completo).toBe(false);
  });

  it('completo quando tudo foi gravado ou está na fila', () => {
    const r = resumirOperacoes([R('PESAGENS', 'feito', 3, 3), R('REMANEJAMENTO', 'fila', 3, 3)]);
    expect(r.completo).toBe(true);
    expect(r.pendentes).toBe(0);
  });

  it('textos distinguem entrou, fila, recusado e pendente', () => {
    expect(textoOperacao(R('PESAGENS', 'feito', 20, 20))).toContain('20 de 20 gravado');
    expect(textoOperacao(R('PESAGENS', 'fila', 20, 20))).toContain('guardado');
    expect(textoOperacao(R('CASTRACAO', 'recusado', 2, 0, 'fêmea'))).toContain('recusado');
    expect(textoOperacao(R('DESMAMA', 'pendente', 2, 0, 'sem conexão'))).toContain('pendente');
  });
});

describe('conferência da sessão', () => {
  const base = {
    linhas: [{ brinco: '10' }],
    pesados: [{ fazenda_id: 'F1' }],
    faixas: [] as FaixaApartacao[],
    sanitario: SANITARIO_VAZIO,
    data: '2026-01-01',
    fazendaPadrao: 'F1',
  };

  it('sessão limpa passa', () => {
    expect(validarSessaoCurral(base)).toBeNull();
  });

  it('ECC fora de 1 a 5, faixa incompleta e desmama sem nascimento barram', () => {
    expect(validarSessaoCurral({ ...base, linhas: [{ brinco: '10', ecc: '7' }] })).toMatch(/ECC/);
    expect(validarSessaoCurral({ ...base, faixas: [F('300', '', '')] })).toMatch(
      /Faixa de apartação 1/
    );
    expect(validarSessaoCurral({ ...base, linhas: [{ brinco: '10', desmamar: true }] })).toMatch(
      /nascimento/
    );
  });

  it('desmama de fazendas diferentes é barrada', () => {
    expect(
      validarSessaoCurral({
        ...base,
        linhas: [
          { brinco: '1', desmamar: true, data_nascimento: '2025-01-01', fazenda_id: 'F1' },
          { brinco: '2', desmamar: true, data_nascimento: '2025-01-01', fazenda_id: 'F2' },
        ],
      })
    ).toMatch(/uma fazenda por vez/);
  });

  it('manejo sanitário ativo sem fazenda barra', () => {
    expect(
      validarSessaoCurral({
        ...base,
        pesados: [{}],
        fazendaPadrao: '',
        sanitario: { ...SANITARIO_VAZIO, ativo: true, titulo: 'x', produto_id: 'p', dose: '1 ml' },
      })
    ).toMatch(/sem fazenda/);
  });
});
