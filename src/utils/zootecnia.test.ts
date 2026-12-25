import { describe, it, expect } from 'vitest';
import {
  WEIGHT_CLASS_LABELS,
  arrobasCarcaca,
  classifyVariation,
  computeGmd,
  getCarcassYield,
  getSlaughterTarget,
  getWeightLimits,
  gmdLevel,
  isFemale,
  isGmdImplausivel,
  normalizeBreedKey,
  projectDaysToTarget,
  fatorKg,
  custoPorKg,
} from './zootecnia';

describe('zootecnia', () => {
  it('normaliza raça com acento e espaços', () => {
    expect(normalizeBreedKey('Nelore ')).toBe('nelore');
    expect(normalizeBreedKey('Guzerá')).toBe('guzera');
    expect(normalizeBreedKey(undefined)).toBe('');
  });

  it('meta de abate considera raça e sexo, com fallback', () => {
    expect(getSlaughterTarget('Nelore', 'MACHO')).toBe(480);
    expect(getSlaughterTarget('Nelore', 'FEMEA')).toBe(420);
    expect(getSlaughterTarget('Nelore', 'F')).toBe(420);
    expect(getSlaughterTarget('Raça X', 'M')).toBe(500);
    expect(isFemale('Fêmea')).toBe(true);
  });

  it('arroba de carcaça usa rendimento da raça e 15 kg', () => {
    expect(getCarcassYield('Angus')).toBe(58);
    expect(arrobasCarcaca(500, 50)).toBeCloseTo(16.667, 2);
    expect(arrobasCarcaca(500, 58)).toBeCloseTo(19.333, 2);
    expect(arrobasCarcaca(0, 50)).toBe(0);
  });

  it('limites de peso por categoria', () => {
    expect(getWeightLimits('bezerro')).toEqual({ min: 20, max: 300 });
    expect(getWeightLimits('Categoria nova').max).toBe(1200);
  });

  it('classifica variação entre pesagens', () => {
    expect(classifyVariation(10)).toBe('ok');
    expect(classifyVariation(-20)).toBe('warn');
    expect(classifyVariation(31)).toBe('confirm');
  });

  it('GMD: intervalo normal, mesmo dia e dados inválidos', () => {
    expect(computeGmd(330, '2026-02-01', 300, '2026-01-02')).toBeCloseTo(1.0, 5);
    expect(computeGmd(330, '2026-01-02', 300, '2026-01-02')).toBeNull();
    expect(computeGmd(330, '2026-01-01', 300, '2026-01-02')).toBeNull();
    expect(computeGmd(330, '2026-02-01', null, null)).toBeNull();
    // PCT-20/REB-14: menos de 21 dias entre pesagens não gera GMD (a menos que o chamador baixe o mínimo)
    expect(computeGmd(310, '2026-01-12', 300, '2026-01-02')).toBeNull();
    expect(computeGmd(310, '2026-01-12', 300, '2026-01-02', 7)).toBeCloseTo(1.0, 5);
    expect(computeGmd(310, '2026-01-23', 300, '2026-01-02')).toBeCloseTo(10 / 21, 5);
    expect(computeGmd(330, 'x', 300, '2026-01-02')).toBeNull();
  });

  it('GMD negativo é preservado (perda de peso)', () => {
    expect(computeGmd(290, '2026-01-11', 300, '2026-01-01', 1)).toBeCloseTo(-1, 5);
  });

  it('nível de GMD usa limiares únicos', () => {
    expect(gmdLevel(0.9)).toBe('high');
    expect(gmdLevel(0.8)).toBe('high');
    expect(gmdLevel(0.5)).toBe('medium');
    expect(gmdLevel(0.1)).toBe('low');
    expect(gmdLevel(-0.2)).toBe('low');
  });

  it('GMD impossível (erro de digitação) é sinalizado, GMD de terminação forte não', () => {
    expect(isGmdImplausivel(350)).toBe(true); // +350 kg em 1 dia
    expect(isGmdImplausivel(-4)).toBe(true);
    expect(isGmdImplausivel(1.8)).toBe(false);
    expect(isGmdImplausivel(3)).toBe(false);
    expect(isGmdImplausivel(null)).toBe(false);
    expect(isGmdImplausivel(Number.NaN)).toBe(false);
  });

  it('projeção de dias até o alvo', () => {
    expect(projectDaysToTarget(500, 480, 1)).toBe(0);
    expect(projectDaysToTarget(400, 480, 0.8)).toBe(100);
    expect(projectDaysToTarget(400, 480, 0)).toBeNull();
    expect(projectDaysToTarget(400, 480, null)).toBeNull();
  });
});

describe('meta de abate única e GMD com perda de peso', () => {
  it('macho usa o peso do boi gordo das Configurações; fêmea é proporcional à raça', async () => {
    const { metaAbateKg } = await import('./zootecnia');
    expect(metaAbateKg('Nelore', 'M', 500)).toBe(500);
    expect(metaAbateKg('Nelore', 'F', 480)).toBe(420); // 480 × 420/480
    expect(metaAbateKg('Angus', 'F', 520)).toBe(460);
    expect(metaAbateKg(null, 'F', 500)).toBe(440); // padrão 440/500
    expect(metaAbateKg('Nelore', 'M', null)).toBe(500);
    expect(metaAbateKg('Nelore', 'M', 0)).toBe(500);
  });

  it('calculateGMD devolve negativo quando o animal perdeu peso', async () => {
    const { calculateGMD } = await import('./animalUtils');
    expect(calculateGMD(400, 380, 20)).toBe(-1);
    expect(calculateGMD(400, 430, 30)).toBe(1);
    expect(calculateGMD(400, 430, 0)).toBe(0);
  });
});

describe('faixa de peso da pesagem', () => {
  it('sem peso anterior vale a faixa da categoria', async () => {
    const { limitesDePesagem } = await import('./zootecnia');
    expect(limitesDePesagem('Garrote', null)).toEqual({ min: 80, max: 480 });
  });

  it('garrote que terminou a 490 kg não é mais barrado pela categoria desatualizada', async () => {
    const { limitesDePesagem } = await import('./zootecnia');
    const l = limitesDePesagem('Garrote', 470);
    expect(490).toBeLessThanOrEqual(l.max);
    expect(l.max).toBe(611);
  });

  it('erro de digitação continua barrado (49 e 4900 para um animal de 470 kg)', async () => {
    const { limitesDePesagem } = await import('./zootecnia');
    const l = limitesDePesagem('Boi', 470);
    expect(49).toBeLessThan(l.min);
    expect(4900).toBeGreaterThan(l.max);
  });
});

describe('arrobas produzidas no confinamento', () => {
  it('300 kg → 540 kg a 52%: usa o rendimento de entrada (48%), não o médio sobre o ganho', async () => {
    const { arrobasProduzidasPorAnimal } = await import('./zootecnia');
    // saída 280,8 kg de carcaça; entrada 144 kg → 136,8 kg ÷ 15 = 9,12 @
    expect(arrobasProduzidasPorAnimal(300, 540, 52)).toBeCloseTo(9.12, 2);
    // fórmula antiga: (540-300) × 52% ÷ 15 = 8,32 @ (subestimava)
    expect(arrobasProduzidasPorAnimal(300, 540, 52)).toBeGreaterThan((240 * 0.52) / 15);
  });

  it('rendimento de entrada informado vence a premissa', async () => {
    const { arrobasProduzidasPorAnimal } = await import('./zootecnia');
    expect(arrobasProduzidasPorAnimal(300, 540, 52, 50)).toBeCloseTo(
      (540 * 0.52 - 300 * 0.5) / 15,
      6
    );
  });

  it('dados faltando ou inválidos dão zero', async () => {
    const { arrobasProduzidasPorAnimal } = await import('./zootecnia');
    expect(arrobasProduzidasPorAnimal(0, 540, 52)).toBe(0);
    expect(arrobasProduzidasPorAnimal(300, 0, 52)).toBe(0);
    expect(arrobasProduzidasPorAnimal(300, 540, 0)).toBe(0);
  });

  it('perda de peso aparece negativa (não some)', async () => {
    const { arrobasProduzidasPorAnimal } = await import('./zootecnia');
    expect(arrobasProduzidasPorAnimal(500, 450, 52)).toBeLessThan(0);
  });

  it('peso ajustado aos 205 dias: fórmula do melhoramento', async () => {
    const { pesoAjustado205 } = await import('./zootecnia');
    // (200 − 30) ÷ 180 × 205 + 30
    expect(pesoAjustado205(200, 180, 30)).toBeCloseTo(223.61, 2);
    // na idade de referência o ajuste devolve o próprio peso
    expect(pesoAjustado205(210, 205, 30)).toBeCloseTo(210, 6);
    // sem peso ao nascer usa o padrão de 30 kg
    expect(pesoAjustado205(200, 180)).toBeCloseTo(223.61, 2);
  });

  it('peso ajustado aos 205 dias: fora da janela ou dado inválido devolve null', async () => {
    const { pesoAjustado205 } = await import('./zootecnia');
    expect(pesoAjustado205(150, 90, 30)).toBeNull();
    expect(pesoAjustado205(400, 400, 30)).toBeNull();
    expect(pesoAjustado205(0, 200, 30)).toBeNull();
    // nascer maior que o peso do dia é dado ruim: cai no padrão; padrão ≥ peso → null
    expect(pesoAjustado205(25, 200, 40)).toBeNull();
  });
});

describe('conversão para kg com peso por unidade', () => {
  it('massa converte como antes e ignora o peso', () => {
    expect(fatorKg('kg', 25)).toBe(1);
    expect(fatorKg('ton')).toBe(1000);
  });
  it('saco com peso informado usa o peso; sem peso não converte', () => {
    expect(fatorKg('saco', 25)).toBe(25);
    expect(fatorKg('saco')).toBeNull();
    expect(fatorKg('saco', 0)).toBeNull();
  });
  it('custo por kg do saco = custo do saco / peso', () => {
    expect(custoPorKg(50, 'saco', 25)).toBe(2);
    expect(custoPorKg(50, 'saco')).toBeNull();
  });
});

describe('classes de peso', () => {
  it('o rótulo fala da meta de abate, como a conta do servidor, e não de quilos fixos', () => {
    const textos = Object.values(WEIGHT_CLASS_LABELS);
    expect(textos.filter((t) => /\d\s*kg/.test(t))).toEqual([]);
    expect(textos.every((t) => /meta/.test(t))).toBe(true);
  });
});
