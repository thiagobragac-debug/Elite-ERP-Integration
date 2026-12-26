import { describe, expect, it } from 'vitest';
import {
  cadastroDaEspecie,
  femeasPorMacho,
  palavraDoPapel,
  pesagemMinKg,
  temAbate,
  temControleDeVermes,
  uaFromPeso,
  vendePorKgDeCarcaca,
} from '../../constants/especies';
import { limiteDaEspecie, telaForaDaEspecie } from '../../constants/telasPorEspecie';
import { erroDasCrias, maximoDeCrias } from '../../pages/Bovinocultura/components/CriasDoParto';
import { montaPesagensDaSessao } from '../../pages/Bovinocultura/components/curralSessao';
import {
  categoriaDoAnimalComprado,
  categoriasDaCompra,
  pesoNaFaixa,
} from '../../pages/Bovinocultura/PurchaseManagement/utils/purchaseRules';
import { basesDoAcerto, calcularAcerto, nomeDaBase, nomeDoPreco } from '../../utils/acertoRomaneio';
import { calculateAnimalCategory } from '../../utils/animalUtils';
import { pesoDesmamaAjustado } from '../../utils/desmama';
import { faltaMarcarCriacao } from '../../utils/especiesDaFazenda';
import {
  elegivelAbate,
  limitesDePesagem,
  metaAbateKg,
  pesoAjustado205,
} from '../../utils/zootecnia';

const cat = (
  especieId: string,
  sexo: string,
  meses: number,
  peso: number,
  ctx: Record<string, unknown> = {}
) =>
  calculateAnimalCategory(
    sexo,
    peso,
    meses,
    { pesoBoiGordo: 450, idadeVaca: 24 },
    {
      especieId,
      ...ctx,
    }
  );

describe('ovinos e caprinos', () => {
  it('categorias, limite e telas próprias', () => {
    expect([cat('ovino', 'M', 3, 18), cat('ovino', 'F', 3, 16)]).toEqual(['Cordeiro', 'Cordeira']);
    expect([cat('ovino', 'M', 10, 34), cat('ovino', 'F', 10, 30)]).toEqual(['Borrego', 'Borrega']);
    expect(cat('ovino', 'F', 30, 50, { partos: 1 })).toBe('Ovelha');
    expect([cat('caprino', 'M', 3, 12), cat('caprino', 'F', 10, 25)]).toEqual(['Cabrito', 'Marrã']);
    expect(cat('caprino', 'F', 30, 40, { partos: 1 })).toBe('Cabra');
    for (const id of ['ovino', 'caprino']) {
      expect(cadastroDaEspecie(id)).toEqual({ especie_id: id, aptidao_id: 'corte' });
      expect(limiteDaEspecie(id)).toBe('ovinos_caprinos');
      expect(telaForaDaEspecie('/rebanho/confinamento', id)).toBe('Confinamento');
      expect(telaForaDaEspecie('/rebanho/romaneio', id)).toBeNull();
      expect([temAbate(id), temControleDeVermes(id), vendePorKgDeCarcaca(id)]).toEqual([
        true,
        true,
        true,
      ]);
    }
    expect([temControleDeVermes(null), vendePorKgDeCarcaca(null)]).toEqual([false, false]);
    expect(vendePorKgDeCarcaca('equino')).toBe(false);
    expect([femeasPorMacho('ovino', 30), femeasPorMacho(null, 30)]).toEqual([50, 30]);
    expect(uaFromPeso(0, 'Ovelha', 'ovino')).toBe(0.11);
  });

  it('nomes no meio da frase, no singular e no plural', () => {
    expect(palavraDoPapel('cria_macho', 'ovino', true)).toBe('cordeiros');
    expect(palavraDoPapel('reprodutor', 'caprino')).toBe('bode');
    expect(palavraDoPapel('adulto', 'ovino', true)).toBe('capões');
    expect(palavraDoPapel('cria_macho', null)).toBe('bezerro');
    expect(palavraDoPapel('matriz', 'zz_nova', true)).toBe('animais');
  });

  it('pesagem: 3 kg passam em cordeiro e continuam barrados no gado', () => {
    expect([pesagemMinKg('ovino'), pesagemMinKg('caprino'), pesagemMinKg(null)]).toEqual([
      0.5, 0.5, 5,
    ]);
    expect([pesoNaFaixa(3, 'ovino'), pesoNaFaixa(3)]).toEqual([true, false]);
    expect(limitesDePesagem('Cordeiro', null, 'ovino').min).toBeLessThan(3);
    const lido = { id: 'a', brinco: '1', peso: '3,2' };
    expect(
      montaPesagensDaSessao([{ ...lido, especie_id: 'ovino' }], 't', 'f', '2026-12-25')
    ).toHaveLength(1);
    expect(montaPesagensDaSessao([lido], 't', 'f', '2026-12-25')).toHaveLength(0);
  });

  it('desmama ajustada na idade e com o peso ao nascer da criação', () => {
    // (18 − 4) ÷ 70 × 90 + 4
    expect(pesoDesmamaAjustado(18, 70, 4, 'ovino')).toEqual({ kg: 22, estimado: false });
    expect(pesoDesmamaAjustado(17.5, 90, null, 'ovino')).toEqual({ kg: 17.5, estimado: true });
    // 20 kg é peso de entrada de comprado, não de nascimento
    expect(pesoDesmamaAjustado(24, 90, 20, 'ovino')?.estimado).toBe(true);
    expect(pesoAjustado205(18, 70, 4, 'ovino')).toBeCloseTo(22, 6);
    expect(pesoAjustado205(18, 200, 4, 'ovino')).toBeNull();
  });

  it('parto: até quatro crias e peso de cordeiro', () => {
    const cria = (peso: string) =>
      ({ vivo: true, sexo: 'Macho', brinco: '', peso }) as Parameters<typeof erroDasCrias>[0][0];
    expect([maximoDeCrias('ovino'), maximoDeCrias('caprino'), maximoDeCrias(null)]).toEqual([
      4, 4, 3,
    ]);
    expect(erroDasCrias([cria('3,4'), cria('2,9')], 'ovino')).toBeNull();
    expect(erroDasCrias([cria('32')], 'ovino')).toMatch(/entre 0,5 e 10 kg/);
    expect(erroDasCrias([cria('0,2')], 'caprino')).toMatch(/entre 0,5 e 8 kg/);
  });

  it('abate: cordeiro vai, carneiro e bode de cobertura não; a meta é a da criação', () => {
    const e = (especie_id: string, categoria: string, sexo = 'M') =>
      elegivelAbate({ especie_id, categoria, sexo, finalidade: 'Corte' });
    expect([e('ovino', 'Cordeiro'), e('caprino', 'Cabrito')]).toEqual([true, true]);
    expect([e('ovino', 'Carneiro'), e('caprino', 'Bode')]).toEqual([false, false]);
    expect(metaAbateKg('Dorper', 'M', 450, 'ovino')).toBe(38);
    expect(metaAbateKg('Boer', 'F', 450, 'caprino')).toBe(28);
  });

  it('acerto por quilo de carcaça, sem arroba, com o rendimento conferido', () => {
    expect(basesDoAcerto('ovino')).toEqual(['CARCACA', 'PESO_VIVO', 'CABECA', 'VALOR']);
    expect(basesDoAcerto('equino')).toEqual(['PESO_VIVO', 'CABECA', 'VALOR']);
    expect(nomeDaBase('CARCACA', 'ovino')).toMatch(/^Kg de carcaça/);
    expect(nomeDoPreco('CARCACA', 'caprino')).toBe('Preço por kg de carcaça (R$/kg)');
    expect(nomeDoPreco('CARCACA')).toBe('Preço da arroba (R$/@)');
    const venda = {
      base: 'CARCACA' as const,
      especieId: 'ovino',
      animais: 10,
      pesoEmbarqueKg: 400,
      preco: 28,
    };
    expect(calcularAcerto({ ...venda, pesoCarcacaKg: 184 })).toMatchObject({
      arrobas: null,
      bruto: 5152,
      rendimentoPct: 46,
      erro: null,
    });
    expect(calcularAcerto({ ...venda, pesoCarcacaKg: 380 }).erro).toMatch(/fora do plausível/);
    expect(calcularAcerto({ ...venda, pesoCarcacaKg: 184, preco: 0 }).erro).toMatch(
      /quilo de carcaça/
    );
  });

  it('compra: categorias da criação, trocadas pelo sexo do animal', () => {
    const nomes = categoriasDaCompra('ovino').map((c) => c.valor);
    expect(nomes).toEqual(expect.arrayContaining(['Cordeiro', 'Ovelha', 'Carneiro', 'Misto']));
    expect(nomes).not.toContain('Garrote');
    expect(categoriaDoAnimalComprado('Cordeiro', 'F', 'ovino')).toBe('Cordeira');
    expect(categoriaDoAnimalComprado('Borrego', 'F', 'ovino')).toBe('Borrega');
    expect(categoriaDoAnimalComprado('Bode', 'F', 'caprino')).toBe('Cabra');
    expect(categoriaDoAnimalComprado('Marrã', 'M', 'caprino')).toBe('Bodete');
    expect(categoriaDoAnimalComprado('Ovelha', 'M', 'ovino')).toBe('Capão');
    expect(categoriaDoAnimalComprado('Garrote', 'F')).toBe('Novilha');
  });

  it('adicional pago sem fazenda marcada pede o passo que falta', () => {
    expect(faltaMarcarCriacao('ovinos_caprinos', [['bovino'], null])).toBe(true);
    expect(faltaMarcarCriacao('ovinos_caprinos', [['bovino', 'caprino']])).toBe(false);
    expect(faltaMarcarCriacao(null, [])).toBe(false);
    expect(faltaMarcarCriacao('bovinos', [null])).toBe(false);
  });
});
