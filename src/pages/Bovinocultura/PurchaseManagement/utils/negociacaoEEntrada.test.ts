import { describe, it, expect } from 'vitest';
import {
  categoriaDoAnimalComprado,
  categoriasDaCompra,
  gerarContaComissao,
  gerarContaFrete,
  idadePadraoMeses,
  nascimentoEstimado,
  precoArrobaEquivalente,
  valorPelaNegociacao,
} from './purchaseRules';

describe('forma de negociação: valor do lote a partir do preço combinado', () => {
  it('por @ viva: preço × peso ÷ 30 (mesmo cálculo do teste ao vivo: 2.400 kg a R$ 330/@ = R$ 26.400)', () => {
    expect(valorPelaNegociacao('ARROBA', 330, { cabecas: 10, pesoKg: 2400 })).toBe(26400);
  });

  it('por kg vivo', () => {
    expect(valorPelaNegociacao('KG', '11,5'.replace(',', '.'), { cabecas: 10, pesoKg: 2340 })).toBe(
      26910
    );
  });

  it('por cabeça: preço × cabeças, sem precisar de peso', () => {
    expect(valorPelaNegociacao('CABECA', 2650, { cabecas: 48 })).toBe(127200);
  });

  it('valor fechado nunca é recalculado', () => {
    expect(valorPelaNegociacao('TOTAL', 330, { cabecas: 10, pesoKg: 2400 })).toBeNull();
  });

  it('falta o dado da forma escolhida: não calcula (não zera o campo digitado)', () => {
    expect(valorPelaNegociacao('ARROBA', 330, { cabecas: 10 })).toBeNull();
    expect(valorPelaNegociacao('KG', 11, { pesoKg: 0 })).toBeNull();
    expect(valorPelaNegociacao('CABECA', 2650, { cabecas: 0 })).toBeNull();
    expect(valorPelaNegociacao('ARROBA', 0, { cabecas: 10, pesoKg: 2400 })).toBeNull();
  });

  it('preço por @ equivalente do valor fechado', () => {
    expect(precoArrobaEquivalente(26400, 2400)).toBe(330);
    expect(precoArrobaEquivalente(0, 2400)).toBeNull();
    expect(precoArrobaEquivalente(26400, 0)).toBeNull();
  });
});

describe('idade e categoria dos animais comprados', () => {
  it('idade típica por categoria; Misto não tem', () => {
    expect(idadePadraoMeses('Garrote')).toBe(18);
    expect(idadePadraoMeses('Bezerro')).toBe(8);
    expect(idadePadraoMeses('Misto')).toBeNull();
    expect(idadePadraoMeses('')).toBeNull();
  });

  it('nascimento estimado = compra menos a idade, sem estourar o fim de mês', () => {
    expect(nascimentoEstimado('2026-12-07', 18)).toBe('2025-06-07');
    expect(nascimentoEstimado('2026-03-31', 1)).toBe('2026-02-28');
    expect(nascimentoEstimado('2026-12-07', 0)).toBeNull();
    expect(nascimentoEstimado('2026-12-07', '')).toBeNull();
    expect(nascimentoEstimado('', 18)).toBeNull();
    expect(nascimentoEstimado('2026-12-07', 9999)).toBeNull();
  });

  it('sem idade conhecida a fêmea não herda a categoria de macho (e vice-versa)', () => {
    expect(categoriaDoAnimalComprado('Garrote', 'F')).toBe('Novilha');
    expect(categoriaDoAnimalComprado('Garrote', 'M')).toBe('Garrote');
    expect(categoriaDoAnimalComprado('Bezerro', 'F')).toBe('Bezerra');
    expect(categoriaDoAnimalComprado('Novilha', 'M')).toBe('Garrote');
    expect(categoriaDoAnimalComprado('Vaca', 'M')).toBe('Boi');
    expect(categoriaDoAnimalComprado('Boi', 'F')).toBe('Novilha');
  });

  it('Misto ou vazio não vira categoria de animal', () => {
    expect(categoriaDoAnimalComprado('Misto', 'M')).toBeNull();
    expect(categoriaDoAnimalComprado('', 'F')).toBeNull();
    expect(categoriaDoAnimalComprado(null, 'F')).toBeNull();
  });
});

describe('frete e comissão: quem recebe', () => {
  it('frete FOB leva o nome da transportadora para vincular ao parceiro cadastrado', () => {
    const p = gerarContaFrete('abcdef1234', null, {
      frete_por_conta: 'FOB',
      valor_frete: 600,
      data_compra: '2026-10-08',
      transportadora: 'Transportes Boa Viagem',
    });
    expect(p?.semFornecedor).toBe(true);
    expect(p?.parceiroNome).toBe('Transportes Boa Viagem');
  });

  it('sem transportadora informada não há parceiro a vincular', () => {
    const p = gerarContaFrete('abcdef1234', null, {
      frete_por_conta: 'FOB',
      valor_frete: 600,
      data_compra: '2026-10-08',
    });
    expect(p?.parceiroNome).toBeUndefined();
  });

  it('comissão leva o nome do corretor', () => {
    const p = gerarContaComissao('abcdef1234', null, {
      comissao_corretor: 500,
      nome_corretor: ' João Leiloeiro ',
      data_compra: '2026-10-08',
    });
    expect(p?.parceiroNome).toBe('João Leiloeiro');
    expect(
      gerarContaComissao('abcdef1234', null, { comissao_corretor: 0, data_compra: '2026-10-08' })
    ).toBeNull();
  });
});

describe('validação: forma de pagamento e preço por cabeça', () => {
  const base = {
    fornecedor_id: 'f',
    data_compra: '2026-01-10',
    gta_emissao: '',
    gta_validade: '',
    data_chegada: '',
    quantidade_cabecas: '10',
    peso_total_kg: '',
    preco_arroba: '2650',
    valor_total: '26500',
    valor_desconto: '',
    integracao_financeira: 'new',
    forma_pagamento: 'avista',
    valor_entrada: '',
    num_parcelas: '1',
    data_primeiro_vencimento: '',
    fazenda_destino_id: 'faz-1',
    placa_veiculo: '',
  };

  it('preço por cabeça não exige peso de balança', async () => {
    const { validarCompra } = await import('./purchaseRules');
    expect(validarCompra({ ...base, forma_negociacao: 'CABECA' })).toBeNull();
  });

  it('preço por @ continua exigindo o peso', async () => {
    const { validarCompra } = await import('./purchaseRules');
    expect(validarCompra({ ...base, forma_negociacao: 'ARROBA' })?.mensagem).toContain(
      'peso total'
    );
  });

  it('forma de pagamento vazia com fatura nova é recusada (antes gerava compra sem título)', async () => {
    const { validarCompra } = await import('./purchaseRules');
    expect(
      validarCompra({ ...base, forma_negociacao: 'CABECA', forma_pagamento: '' })?.mensagem
    ).toContain('forma de pagamento');
    expect(
      validarCompra({
        ...base,
        forma_negociacao: 'CABECA',
        forma_pagamento: '',
        integracao_financeira: 'existing',
      })
    ).toBeNull();
  });
});

describe('compra em outra criação', () => {
  const nomes = (especie?: string) => categoriasDaCompra(especie).map((c) => c.valor);

  it('o seletor do gado segue o mesmo e o do búfalo não oferece boi nem vaca', () => {
    expect(categoriasDaCompra().map((c) => c.rotulo)).toEqual([
      'Bezerro (0–12m)',
      'Novilha (13–24m)',
      'Garrote (13–24m)',
      'Boi (25–36m)',
      'Vaca (> 36m)',
      'Touro (> 36m)',
      'Misto',
    ]);
    expect(nomes('bubalino')).toEqual([
      'Bezerro',
      'Novilha',
      'Garrote',
      'Búfalo',
      'Búfala',
      'Touro',
      'Misto',
    ]);
    expect(nomes('equino')).toEqual(['Potro', 'Potra', 'Égua', 'Garanhão', 'Cavalo', 'Misto']);
  });

  it('animal do outro sexo ganha a categoria equivalente da própria criação', () => {
    expect(categoriaDoAnimalComprado('Touro', 'F', 'bubalino')).toBe('Búfala');
    expect(categoriaDoAnimalComprado('Búfala', 'M', 'bubalino')).toBe('Búfalo');
    expect(categoriaDoAnimalComprado('Touro', 'F')).toBe('Vaca');
    expect(idadePadraoMeses('Búfala')).toBe(48);
  });
});
