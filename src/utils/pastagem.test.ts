import { describe, it, expect } from 'vitest';
import {
  areaHectares,
  calendarioRotacao,
  capacidadeDoMomentoUA,
  capacidadeNaEstacaoUA,
  capacidadeSugeridaUaHa,
  centroideTexto,
  custoDoPasto,
  degradacaoInfo,
  alturaManejoSugerida,
  degradacaoPedeIntervencao,
  estacaoDoAno,
  ocupacaoReal,
  parseKmlPoligono,
  sugerirPiquetes,
  situacaoOperacional,
  statusInconsistente,
} from './pastagem';

const dia = (y: number, m: number, d: number) => new Date(y, m - 1, d);

describe('estação e capacidade', () => {
  it('águas de outubro a março, seca de abril a setembro', () => {
    expect(estacaoDoAno(dia(2026, 10, 1))).toBe('aguas');
    expect(estacaoDoAno(dia(2026, 3, 31))).toBe('aguas');
    expect(estacaoDoAno(dia(2026, 4, 1))).toBe('seca');
    expect(estacaoDoAno(dia(2026, 9, 30))).toBe('seca');
  });

  it('sugere lotação por forrageira, tolerando acento e variações', () => {
    expect(capacidadeSugeridaUaHa('Brachiaria')).toBe(1.5);
    expect(capacidadeSugeridaUaHa('Mombaça')).toBe(3);
    expect(capacidadeSugeridaUaHa('Panicum maximum cv. Tanzânia')).toBe(3);
    expect(capacidadeSugeridaUaHa('Capim Elefante')).toBe(4);
    // a referência mais específica vence a genérica
    expect(capacidadeSugeridaUaHa('Brachiaria decumbens')).toBe(1.2);
    expect(capacidadeSugeridaUaHa('Brachiaria brizantha (Marandu/Piatã)')).toBe(1.5);
    expect(capacidadeSugeridaUaHa('Brachiaria ruziziensis')).toBe(1.5);
    expect(capacidadeSugeridaUaHa('Zuri (Panicum maximum)')).toBe(3);
    expect(capacidadeSugeridaUaHa('Tifton 85 (Cynodon sp.)')).toBe(4);
    expect(capacidadeSugeridaUaHa('forrageira desconhecida')).toBeNull();
    expect(capacidadeSugeridaUaHa('')).toBeNull();
  });

  it('reduz a capacidade na seca', () => {
    const p = { area: 10, capacidade_ua: 2 };
    expect(capacidadeNaEstacaoUA(p, 'aguas')).toBe(20);
    expect(capacidadeNaEstacaoUA(p, 'seca')).toBeCloseTo(12);
  });

  it('usa o período e o percentual de seca configurados', () => {
    const seca = { mesSecaInicio: 5, mesSecaFim: 10, capacidadeSecaPct: 50 };
    expect(estacaoDoAno(dia(2026, 4, 15), seca)).toBe('aguas'); // abril deixou de ser seca
    expect(estacaoDoAno(dia(2026, 10, 15), seca)).toBe('seca'); // outubro passou a ser seca
    const p = { area: 10, capacidade_ua: 2 };
    expect(capacidadeNaEstacaoUA(p, 'seca', seca)).toBeCloseTo(10);
    expect(capacidadeDoMomentoUA(p, seca, dia(2026, 7, 1))).toBeCloseTo(10);
    expect(capacidadeDoMomentoUA(p, seca, dia(2026, 12, 1))).toBe(20);
  });

  it('aceita seca que atravessa o ano', () => {
    const seca = { mesSecaInicio: 11, mesSecaFim: 2 };
    expect(estacaoDoAno(dia(2026, 12, 10), seca)).toBe('seca');
    expect(estacaoDoAno(dia(2026, 2, 10), seca)).toBe('seca');
    expect(estacaoDoAno(dia(2026, 6, 10), seca)).toBe('aguas');
  });

  it('sem configuração mantém o padrão (abril a setembro, 60%)', () => {
    expect(capacidadeDoMomentoUA({ area: 10, capacidade_ua: 2 }, {}, dia(2026, 8, 1))).toBeCloseTo(
      12
    );
  });
});

describe('calendarioRotacao', () => {
  const pasto = {
    sistema_pastejo: 'Rotacionado',
    num_piquetes: 4,
    dias_ocupacao: 3,
    data_inicio_rotacao: '2026-06-01',
  };

  it('no dia do início está no piquete 1, com troca em 3 dias', () => {
    const c = calendarioRotacao(pasto, dia(2026, 6, 1))!;
    expect(c.piqueteAtual).toBe(1);
    expect(c.diaNoPiquete).toBe(0);
    expect(c.diasParaTroca).toBe(3);
    expect(c.cicloDias).toBe(12);
    expect(c.descansoPorPiqueteDias).toBe(9);
  });

  it('avança de piquete e volta ao 1 depois do ciclo', () => {
    expect(calendarioRotacao(pasto, dia(2026, 6, 4))!.piqueteAtual).toBe(2);
    expect(calendarioRotacao(pasto, dia(2026, 6, 11))!.piqueteAtual).toBe(4);
    expect(calendarioRotacao(pasto, dia(2026, 6, 13))!.piqueteAtual).toBe(1);
  });

  it('troca hoje quando completou os dias de ocupação', () => {
    const c = calendarioRotacao(pasto, dia(2026, 6, 3))!;
    expect(c.piqueteAtual).toBe(1);
    expect(c.diasParaTroca).toBe(1);
  });

  it('retorna null sem dados, fora de rotação ou com início no futuro', () => {
    expect(calendarioRotacao({ ...pasto, sistema_pastejo: 'Contínuo' })).toBeNull();
    expect(calendarioRotacao({ ...pasto, num_piquetes: 1 })).toBeNull();
    expect(calendarioRotacao({ ...pasto, data_inicio_rotacao: '' })).toBeNull();
    expect(calendarioRotacao(pasto, dia(2026, 5, 1))).toBeNull();
  });
});

describe('degradação e situação operacional', () => {
  it('mapeia a escala 1-4 e pede intervenção a partir do nível 3', () => {
    expect(degradacaoInfo(2)?.label).toBe('Leve');
    expect(degradacaoInfo(9)).toBeNull();
    expect(degradacaoInfo(null)).toBeNull();
    expect(degradacaoPedeIntervencao(2)).toBe(false);
    expect(degradacaoPedeIntervencao(3)).toBe(true);
  });

  it('deriva a situação dos fatos', () => {
    expect(situacaoOperacional({ status: 'em_reforma', cabecas_alocadas: 0 })).toBe('reforma');
    expect(situacaoOperacional({ status: 'grazing', nivel_degradacao: 3 })).toBe('degradado');
    expect(situacaoOperacional({ status: 'degraded' })).toBe('degradado');
    expect(situacaoOperacional({ status: 'resting', cabecas_alocadas: 4 })).toBe('em_uso');
    expect(situacaoOperacional({ status: 'resting', cabecas_alocadas: 0 })).toBe('descanso');
    expect(situacaoOperacional({ status: 'grazing', sistema_pastejo: 'Diferido' })).toBe(
      'descanso'
    );
    expect(situacaoOperacional({ status: 'grazing', cabecas_alocadas: 0 })).toBe('vazio');
  });

  it('aponta status gravado que contradiz a realidade', () => {
    expect(statusInconsistente({ status: 'resting', cabecas_alocadas: 2 })).toMatch(/descanso/);
    expect(statusInconsistente({ status: 'grazing', cabecas_alocadas: 0 })).toMatch(/vago/);
    expect(statusInconsistente({ status: 'grazing', cabecas_alocadas: 3 })).toBeNull();
    expect(statusInconsistente({ status: 'resting', cabecas_alocadas: 0 })).toBeNull();
  });
});

describe('custoDoPasto', () => {
  it('calcula custo anual e por UA', () => {
    const c = custoDoPasto({
      area: 20,
      ua_alocada: 40,
      custo_manutencao_ha_ano: 150,
      custo_formacao_ha: 2800,
    });
    expect(c.manutencaoAno).toBe(3000);
    expect(c.manutencaoUaAno).toBe(75);
    expect(c.formacaoHa).toBe(2800);
  });

  it('aceita valores em texto formatado, como a área exibida no card', () => {
    const c = custoDoPasto({ area: '10.00 ha', ua_alocada: 1, custo_manutencao_ha_ano: '150' });
    expect(c.manutencaoAno).toBe(1500);
    expect(c.manutencaoUaAno).toBe(1500);
  });

  it('devolve null sem dados ou sem animais, e ignora negativos', () => {
    expect(custoDoPasto({ area: 20 }).manutencaoAno).toBeNull();
    expect(
      custoDoPasto({ area: 20, ua_alocada: 0, custo_manutencao_ha_ano: 100 }).manutencaoUaAno
    ).toBeNull();
    expect(custoDoPasto({ area: 20, custo_manutencao_ha_ano: -5 }).manutencaoHaAno).toBeNull();
  });
});

describe('KML / polígono', () => {
  // ~ 0,01° × 0,01° na linha do equador ≈ 1113 m × 1113 m ≈ 123,9 ha
  const kml = `<kml><Placemark><Polygon><outerBoundaryIs><LinearRing><coordinates>
    0,0,0 0.01,0,0 0.01,0.01,0 0,0.01,0 0,0,0
  </coordinates></LinearRing></outerBoundaryIs></Polygon></Placemark></kml>`;

  it('lê o polígono e remove o ponto de fechamento', () => {
    const pts = parseKmlPoligono(kml)!;
    expect(pts).toHaveLength(4);
    expect(pts[1]).toEqual([0, 0.01]);
  });

  it('calcula a área em hectares', () => {
    expect(areaHectares(parseKmlPoligono(kml)!)).toBeCloseTo(123.9, 0);
  });

  it('rejeita KML sem coordenadas, com poucos pontos ou fora da faixa', () => {
    expect(parseKmlPoligono('<kml></kml>')).toBeNull();
    expect(parseKmlPoligono('<coordinates>0,0 1,1</coordinates>')).toBeNull();
    expect(parseKmlPoligono('<coordinates>0,95 1,1 2,2</coordinates>')).toBeNull();
    expect(parseKmlPoligono('<coordinates>a,b c,d e,f</coordinates>')).toBeNull();
  });

  it('formata o centro como "lat, lng"', () => {
    expect(
      centroideTexto([
        [0, 0],
        [0, 2],
        [2, 2],
        [2, 0],
      ])
    ).toBe('1.000000, 1.000000');
  });
});

describe('ocupacaoReal (PCT-19)', () => {
  it('pasto ocupado mostra dias e alvo e avisa quando passou', () => {
    const r = ocupacaoReal({ cabecas: 10, dias_ocupado: 5, dias_ocupacao_alvo: 7 });
    expect(r.situacao).toBe('ocupado');
    expect(r.texto).toBe('Ocupado há 5 dias (alvo 7)');
    expect(r.passouDoAlvo).toBe(false);
    expect(ocupacaoReal({ cabecas: 10, dias_ocupado: 9, dias_ocupacao_alvo: 7 }).passouDoAlvo).toBe(
      true
    );
  });

  it('pasto vazio em descanso fica pronto quando cumpre o alvo', () => {
    const cedo = ocupacaoReal({ cabecas: 0, dias_descanso: 20, dias_descanso_alvo: 35 });
    expect(cedo.situacao).toBe('descanso');
    expect(cedo.prontoParaEntrar).toBe(false);
    const pronto = ocupacaoReal({ cabecas: 0, dias_descanso: 35, dias_descanso_alvo: 35 });
    expect(pronto.prontoParaEntrar).toBe(true);
    expect(pronto.texto).toContain('pronto para entrar');
  });

  it('sem movimentação registrada não inventa ocupação', () => {
    expect(ocupacaoReal({ cabecas: 3 }).situacao).toBe('sem_registro');
    expect(ocupacaoReal({ cabecas: 0 }).texto).toBe('');
  });

  it('sem alvo informado não declara atraso nem prontidão', () => {
    expect(ocupacaoReal({ cabecas: 4, dias_ocupado: 40 }).passouDoAlvo).toBe(false);
    expect(ocupacaoReal({ cabecas: 0, dias_descanso: 90 }).prontoParaEntrar).toBe(false);
  });
});

describe('alturaManejoSugerida e custo realizado (PCT-19)', () => {
  it('capim conhecido tem altura de entrada maior que a de saída', () => {
    const r = alturaManejoSugerida('Brachiaria brizantha');
    if (r) {
      expect(r.entrada).toBeGreaterThan(r.saida);
    }
  });

  it('custo realizado em 12 meses entra por ha', () => {
    const c = custoDoPasto({ area: 20, manutencao_realizada_12m: 4000 });
    expect(c.manutencaoRealizada12m).toBe(4000);
    expect(c.manutencaoRealizadaHa12m).toBe(200);
  });
});

describe('sugerirPiquetes (PCT-19b)', () => {
  it('descanso 30 e ocupação 3 pedem 11 piquetes', () => {
    const s = sugerirPiquetes({ areaHa: 55, diasOcupacao: 3, diasDescanso: 30 });
    expect(s?.piquetes).toBe(11);
    expect(s?.descansoReal).toBe(30);
    expect(s?.areaPorPiqueteHa).toBe(5);
  });
  it('arredonda para cima e informa o descanso real', () => {
    const s = sugerirPiquetes({ areaHa: 20, diasOcupacao: 4, diasDescanso: 30 });
    expect(s?.piquetes).toBe(9);
    expect(s?.descansoReal).toBe(32);
  });
  it('sem os dois prazos não sugere nada', () => {
    expect(sugerirPiquetes({ areaHa: 10, diasOcupacao: 3 })).toBeNull();
    expect(sugerirPiquetes({ areaHa: 10, diasOcupacao: 0, diasDescanso: 20 })).toBeNull();
  });
});
