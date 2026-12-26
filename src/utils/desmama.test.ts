import { describe, it, expect } from 'vitest';
import { pesoDesmamaAjustado } from './desmama';
import {
  erroDasCrias,
  criasParaEnvio,
  novaCria,
} from '../pages/Bovinocultura/components/CriasDoParto';
import { faltaDiagnostico } from '../pages/Bovinocultura/components/EtapaCondicao';

describe('peso de desmama ajustado a 205 dias', () => {
  it('nasceu com 32 kg, 190 kg aos 200 dias = 193,95 kg', () => {
    expect(pesoDesmamaAjustado(190, 200, 32)).toEqual({ kg: 193.95, estimado: false });
  });
  it('sem peso ao nascer usa 30 kg e marca como estimado', () => {
    expect(pesoDesmamaAjustado(180, 205, null)).toEqual({ kg: 180, estimado: true });
    // peso inicial de animal comprado não é peso ao nascer
    expect(pesoDesmamaAjustado(180, 205, 150)?.estimado).toBe(true);
  });
  it('sem peso ou idade não calcula', () => {
    expect(pesoDesmamaAjustado(NaN, 205, 32)).toBeNull();
    expect(pesoDesmamaAjustado(180, 0, 32)).toBeNull();
    expect(pesoDesmamaAjustado(25, 100, null)).toBeNull();
  });
});

describe('crias do parto', () => {
  it('no cavalo a cria tem nome, não brinco', () => {
    const repetido = [
      { ...novaCria(), brinco: 'Estrela' },
      { ...novaCria(), brinco: 'estrela ' },
    ];
    expect(erroDasCrias(repetido, 'equino')).toBe('O nome estrela está repetido nas crias.');
    expect(erroDasCrias(repetido, 'bovino')).toMatch(/^O brinco/);
  });
  it('valida peso e brinco repetido só nas vivas', () => {
    expect(erroDasCrias([{ ...novaCria(), peso: '95' }])).toMatch(/entre 1 e 90/);
    expect(
      erroDasCrias([
        { ...novaCria(), brinco: 'b1' },
        { ...novaCria(), brinco: 'B1' },
      ])
    ).toMatch(/repetido/);
    expect(erroDasCrias([{ ...novaCria(), vivo: false, peso: '999' }])).toBeNull();
    expect(erroDasCrias([novaCria(), novaCria()])).toBeNull();
  });
  it('manda sem brinco como nulo (o servidor gera o provisório) e aceita vírgula no peso', () => {
    expect(criasParaEnvio([{ ...novaCria(), peso: '32,5' }])).toEqual([
      { animal_id: null, vivo: true, sexo: 'Macho', brinco: null, peso_nascimento: '32.5' },
    ]);
  });
});

describe('público da etapa do protocolo', () => {
  it('só vazias sem diagnóstico antes é erro; nunca vira todas em silêncio', () => {
    const etapas = [
      { tipo_acao: 'farmaco', publico: 'VAZIAS' as const },
      { tipo_acao: 'diagnostico' },
      { tipo_acao: 'ia', publico: 'VAZIAS' as const },
    ];
    expect(etapas.map((_, k) => faltaDiagnostico(etapas, k))).toEqual([true, false, false]);
    const semDiagnostico = etapas.filter((e) => e.tipo_acao !== 'diagnostico');
    expect(faltaDiagnostico(semDiagnostico, 1)).toBe(true);
  });
});
