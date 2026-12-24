import { describe, it, expect } from 'vitest';
import {
  calcularQuebraTransporte,
  descricaoStatusInicial,
  distribuirSexo,
  divergenciaPesoGrid,
  edicaoBloqueiaFinanceiro,
  loteAceitaAnimais,
  pesoNaFaixa,
  pesoTotalDeChegada,
  quarentenaAte,
  validarCompra,
  validarEntradaAnimais,
  valorFinalNaChegada,
  quebraPedeConfirmacao,
  ratearCustoPorAnimal,
} from './purchaseRules';

const grid = (
  over: Partial<{ brinco: string; rfid: string; sexo: string; peso: string }> = {}
) => ({
  brinco: 'A1',
  rfid: '',
  sexo: 'M',
  peso: '300',
  ...over,
});

const entrada = (over: Record<string, unknown> = {}) => ({
  desm_mode: 'media',
  quantidade_cabecas: '10',
  qtd_machos: '6',
  qtd_femeas: '4',
  animais_grid: [] as ReturnType<typeof grid>[],
  peso_total_kg: '3000',
  ...over,
});

describe('distribuirSexo', () => {
  it('distribui machos primeiro e fêmeas depois', () => {
    const r = distribuirSexo(5, '3', '2');
    expect(r).toEqual({ ok: true, sexos: ['M', 'M', 'M', 'F', 'F'] });
  });

  it('exige que a soma feche com a quantidade da compra', () => {
    const r = distribuirSexo(10, '3', '2');
    expect(r.ok).toBe(false);
    expect(!r.ok && r.mensagem).toContain('soma (5)');
  });

  it('aceita lote só de fêmeas (machos vazio)', () => {
    const r = distribuirSexo(4, '', '4');
    expect(r).toEqual({ ok: true, sexos: ['F', 'F', 'F', 'F'] });
  });

  it('recusa negativos', () => {
    expect(distribuirSexo(2, '-1', '3').ok).toBe(false);
  });
});

describe('validarEntradaAnimais', () => {
  it('lote fechado sem divisão de sexo é recusado', () => {
    const r = validarEntradaAnimais(entrada({ qtd_machos: '', qtd_femeas: '' }));
    expect(r?.etapa).toBe('desmembramento');
    expect(r?.mensagem).toContain('machos');
  });

  it('lote fechado com divisão correta passa', () => {
    expect(validarEntradaAnimais(entrada())).toBeNull();
  });

  it('peso médio fora da faixa do banco é recusado', () => {
    const r = validarEntradaAnimais(entrada({ peso_total_kg: '20' }));
    expect(r?.mensagem).toContain('fora da faixa');
  });

  it('planilha na compra continua indisponível', () => {
    expect(validarEntradaAnimais(entrada({ desm_mode: 'excel' }))?.mensagem).toContain(
      'Importar rebanho'
    );
  });

  it('grid: quantidade de linhas diferente da compra', () => {
    const r = validarEntradaAnimais(
      entrada({ desm_mode: 'grid', quantidade_cabecas: '2', animais_grid: [grid()] })
    );
    expect(r?.mensagem).toContain('identificou 1');
  });

  it('grid: brinco repetido', () => {
    const r = validarEntradaAnimais(
      entrada({
        desm_mode: 'grid',
        quantidade_cabecas: '2',
        animais_grid: [grid({ brinco: 'X' }), grid({ brinco: 'X' })],
      })
    );
    expect(r?.mensagem).toContain('Brincos repetidos');
  });

  it('grid: RFID repetido', () => {
    const r = validarEntradaAnimais(
      entrada({
        desm_mode: 'grid',
        quantidade_cabecas: '2',
        animais_grid: [grid({ brinco: 'A', rfid: '982' }), grid({ brinco: 'B', rfid: '982' })],
      })
    );
    expect(r?.mensagem).toContain('RFIDs repetidos');
  });

  it('grid: sexo em branco é recusado', () => {
    const r = validarEntradaAnimais(
      entrada({ desm_mode: 'grid', quantidade_cabecas: '1', animais_grid: [grid({ sexo: '' })] })
    );
    expect(r?.mensagem).toContain('sexo');
  });

  it('grid: peso fora da faixa e peso inválido', () => {
    const fora = validarEntradaAnimais(
      entrada({ desm_mode: 'grid', quantidade_cabecas: '1', animais_grid: [grid({ peso: '2' })] })
    );
    expect(fora?.mensagem).toContain('fora da faixa');
    const invalido = validarEntradaAnimais(
      entrada({ desm_mode: 'grid', quantidade_cabecas: '1', animais_grid: [grid({ peso: '-3' })] })
    );
    expect(invalido?.mensagem).toContain('Peso inválido');
  });

  it('grid completa e válida passa (peso é opcional)', () => {
    const r = validarEntradaAnimais(
      entrada({
        desm_mode: 'grid',
        quantidade_cabecas: '2',
        animais_grid: [grid({ brinco: 'A' }), grid({ brinco: 'B', sexo: 'F', peso: '' })],
      })
    );
    expect(r).toBeNull();
  });
});

describe('divergenciaPesoGrid', () => {
  it('compara a soma da grid com a balança', () => {
    const d = divergenciaPesoGrid([{ peso: '300' }, { peso: '320' }], '600');
    expect(d).toEqual({ somaKg: 620, diffPct: 3.33 });
  });

  it('não compara quando falta peso em alguma linha ou o total', () => {
    expect(divergenciaPesoGrid([{ peso: '300' }, { peso: '' }], '600')).toBeNull();
    expect(divergenciaPesoGrid([{ peso: '300' }], '')).toBeNull();
  });
});

describe('quebra de transporte e chegada', () => {
  it('calcula a quebra em kg e %', () => {
    expect(calcularQuebraTransporte(10000, 9650)).toEqual({ quebraKg: 350, quebraPct: 3.5 });
  });

  it('quebra negativa quando o lote chega mais pesado', () => {
    expect(calcularQuebraTransporte(1000, 1020)?.quebraPct).toBe(-2);
  });

  it('sem os dois pesos não há quebra', () => {
    expect(calcularQuebraTransporte(0, 900)).toBeNull();
    expect(calcularQuebraTransporte(1000, '')).toBeNull();
  });

  it('converte peso médio em total pela quantidade', () => {
    expect(pesoTotalDeChegada('medio', '315,5'.replace(',', '.'), 20)).toBe(6310);
    expect(pesoTotalDeChegada('total', '6310', 20)).toBe(6310);
    expect(pesoTotalDeChegada('total', '', 20)).toBeNull();
  });
});

describe('quarentena e lote destino', () => {
  it('quarentena vai até chegada + dias', () => {
    expect(quarentenaAte('2026-12-01', 14)).toBe('2026-12-15');
    expect(quarentenaAte('2026-12-20', '21')).toBe('2027-01-10');
    expect(quarentenaAte(null, 14)).toBeNull();
  });

  it('o resumo mostra que o gado está a chegar (não em quarentena) e explica', () => {
    const sem = descricaoStatusInicial(false, 14);
    expect(sem.valor).toBe('A CHEGAR');
    expect(sem.explicacao).toContain('chegada');
    const com = descricaoStatusInicial(true, 21);
    expect(com.explicacao).toContain('21 dia');
  });

  it('só lotes Ativo/Pendente recebem animais', () => {
    expect(loteAceitaAnimais('ATIVO')).toBe(true);
    expect(loteAceitaAnimais('pendente')).toBe(true);
    expect(loteAceitaAnimais(null)).toBe(true);
    expect(loteAceitaAnimais('FINALIZADO')).toBe(false);
    expect(loteAceitaAnimais('ARQUIVADO')).toBe(false);
  });

  it('faixa de peso do banco', () => {
    expect(pesoNaFaixa(5)).toBe(true);
    expect(pesoNaFaixa(1500)).toBe(true);
    expect(pesoNaFaixa(4.9)).toBe(false);
    expect(pesoNaFaixa(1501)).toBe(false);
  });
});

describe('edição de compra', () => {
  it('bloqueia campos financeiros quando há animais ou contas', () => {
    expect(edicaoBloqueiaFinanceiro({ animais: 10, contas: 0 })).toBe(true);
    expect(edicaoBloqueiaFinanceiro({ animais: 0, contas: 2 })).toBe(true);
    expect(edicaoBloqueiaFinanceiro({ animais: 0, contas: 0 })).toBe(false);
  });
});

describe('validarCompra — data da pesagem', () => {
  const base = {
    fornecedor_id: 'f1',
    data_compra: '2026-01-10',
    gta_emissao: '',
    gta_validade: '',
    data_chegada: '',
    quantidade_cabecas: '10',
    peso_total_kg: '3000',
    preco_arroba: '',
    valor_total: '50000',
    valor_desconto: '',
    integracao_financeira: 'existing',
    forma_pagamento: 'avista',
    valor_entrada: '',
    num_parcelas: '1',
    data_primeiro_vencimento: '',
    fazenda_destino_id: 'faz',
    placa_veiculo: '',
  };

  it('pesagem anterior à compra é recusada', () => {
    const r = validarCompra({ ...base, data_pesagem: '2026-01-05' });
    expect(r?.etapa).toBe('destino');
    expect(r?.mensagem).toContain('anterior');
  });

  it('pesagem no futuro é recusada', () => {
    const r = validarCompra({ ...base, data_pesagem: '2999-01-01' });
    expect(r?.mensagem).toContain('futura');
  });

  it('pesagem na data da compra passa', () => {
    expect(validarCompra({ ...base, data_pesagem: '2026-01-10' })).toBeNull();
  });
});

describe('validarCompra — CPF/CNPJ de quem é cadastrado na hora (PCT-15)', () => {
  const base = {
    fornecedor_id: 'f1',
    data_compra: '2026-01-10',
    gta_emissao: '',
    gta_validade: '',
    data_chegada: '',
    quantidade_cabecas: '10',
    peso_total_kg: '3000',
    preco_arroba: '',
    valor_total: '50000',
    valor_desconto: '',
    integracao_financeira: 'existing',
    forma_pagamento: 'avista',
    valor_entrada: '',
    num_parcelas: '1',
    data_primeiro_vencimento: '',
    fazenda_destino_id: 'faz',
    placa_veiculo: '',
  };

  it('documento vazio passa (campo opcional)', () => {
    expect(validarCompra({ ...base, transportadora_doc: '', corretor_doc: '' })).toBeNull();
  });

  it('CNPJ da transportadora inválido é recusado na etapa do destino', () => {
    const r = validarCompra({ ...base, transportadora_doc: '11.111.111/1111-11' });
    expect(r?.etapa).toBe('destino');
    expect(r?.mensagem).toContain('transportadora');
  });

  it('CPF do corretor com poucos dígitos é recusado na etapa da negociação', () => {
    const r = validarCompra({ ...base, corretor_doc: '123' });
    expect(r?.etapa).toBe('negociacao');
    expect(r?.mensagem).toContain('corretor');
  });

  it('CPF válido passa', () => {
    expect(validarCompra({ ...base, corretor_doc: '529.982.247-25' })).toBeNull();
  });
});

describe('valorFinalNaChegada (CPA-02)', () => {
  const base = {
    forma: 'KG' as const,
    precoNegociado: 10,
    precoArroba: null,
    basePeso: 'DESTINO' as const,
    quebraCombinadaPct: null,
    morteTransportePor: 'COMPRADOR' as const,
    valorOriginal: 10000,
    cabecasCompradas: 10,
    pesoOrigemKg: 4000,
    pesoChegadaKg: 3600,
    mortos: 0,
  };
  it('base ORIGEM sem morte do vendedor não muda o valor', () => {
    expect(valorFinalNaChegada({ ...base, basePeso: 'ORIGEM' })).toBeNull();
  });
  it('base DESTINO paga pelo peso de chegada', () => {
    expect(valorFinalNaChegada(base)).toBe(36000);
  });
  it('morte por conta do vendedor reduz proporcionalmente', () => {
    expect(
      valorFinalNaChegada({
        ...base,
        mortos: 1,
        morteTransportePor: 'VENDEDOR',
        pesoChegadaKg: 3240,
      })
    ).toBe(32400);
  });
  it('ORIGEM_COM_QUEBRA desconta a quebra combinada', () => {
    expect(
      valorFinalNaChegada({ ...base, basePeso: 'ORIGEM_COM_QUEBRA', quebraCombinadaPct: 5 })
    ).toBe(38000);
  });
  it('sem peso de chegada na base DESTINO devolve null', () => {
    expect(valorFinalNaChegada({ ...base, pesoChegadaKg: null })).toBeNull();
  });
});

describe('quebraPedeConfirmacao (VIVO-02)', () => {
  it('pede confirmação para ganho de peso ou perda acima de 10%', () => {
    expect(quebraPedeConfirmacao(-1)).toBe(true);
    expect(quebraPedeConfirmacao(12)).toBe(true);
    expect(quebraPedeConfirmacao(5)).toBe(false);
    expect(quebraPedeConfirmacao(null)).toBe(false);
  });
});

describe('ratearCustoPorAnimal (CPA-03)', () => {
  it('por kg, 200 e 300 kg a R$ 10/kg: 2.000 e 3.000', () => {
    expect(ratearCustoPorAnimal(5000, [200, 300], 'KG')).toEqual([2000, 3000]);
  });
  it('por arroba segue o peso; por cabeça divide igual', () => {
    expect(ratearCustoPorAnimal(5000, [200, 300], 'ARROBA')).toEqual([2000, 3000]);
    expect(ratearCustoPorAnimal(5000, [200, 300], 'CABECA')).toEqual([2500, 2500]);
  });
  it('animal sem peso: rateio igual', () => {
    expect(ratearCustoPorAnimal(5000, [200, 0], 'KG')).toEqual([2500, 2500]);
  });
  it('a soma fecha com o custo mesmo com dízima', () => {
    const r = ratearCustoPorAnimal(1000, [100, 100, 100], 'KG');
    expect(r.reduce((s, v) => Math.round((s + v) * 100) / 100, 0)).toBe(1000);
  });
});
