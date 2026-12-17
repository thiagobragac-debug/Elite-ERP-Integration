import { describe, it, expect } from 'vitest';
import {
  avisoSuporteNavegador,
  lerExprCustom,
  linhaVisivel,
  montarTextoSuporte,
  parseWeightString,
  parseWithCustomExpr,
  salvarExprCustom,
} from './scaleParsers';

/*
 * ATENÇÃO: TODAS as linhas abaixo são AMOSTRAS SINTÉTICAS, escritas a partir da documentação
 * pública de cada fabricante. NENHUMA foi capturada de um indicador real. Quando houver captura
 * real (tela Diagnóstico da balança), acrescentar aqui como amostra "real" e registrar em
 * docs/balancas-homologadas.md.
 */

describe('amostras sintéticas por marca', () => {
  it('Tru-Test', () => {
    expect(parseWeightString('RW,0342.7,KG\r\n', 'TRUTEST')).toBe(342.7);
    expect(parseWeightString('WI,0455.0,KG', 'TRUTEST')).toBe(455);
    expect(parseWeightString('RW0342.7KG', 'TRUTEST')).toBe(342.7);
    expect(parseWeightString('\x02RW0342.7KG\x03', 'TRUTEST')).toBe(342.7);
  });

  it('Gallagher', () => {
    expect(parseWeightString('$W,342.7,kg', 'GALLAGHER')).toBe(342.7);
    expect(parseWeightString('$W 410.2 KG', 'GALLAGHER')).toBe(410.2);
  });

  it('Coimma', () => {
    expect(parseWeightString('WT:342.7KG', 'COIMMA')).toBe(342.7);
    expect(parseWeightString('WT: 342.7 KG', 'COIMMA')).toBe(342.7);
    expect(parseWeightString('342.7', 'COIMMA')).toBe(342.7);
  });

  it('Digistar', () => {
    expect(parseWeightString('P:342.7', 'DIGISTAR')).toBe(342.7);
    expect(parseWeightString('342', 'DIGISTAR')).toBe(342);
  });

  it('formato de uma marca não é aceito por outra (sem confusão)', () => {
    expect(parseWeightString('$W,342.7,kg', 'TRUTEST')).toBeNull();
    expect(parseWeightString('RW,0342.7,KG', 'GALLAGHER')).toBeNull();
  });

  it('descarta zero, texto e fora de 5-1500 kg', () => {
    expect(parseWeightString('RW,0000.0,KG', 'TRUTEST')).toBeNull();
    expect(parseWeightString('RW,9999.0,KG', 'TRUTEST')).toBeNull();
    expect(parseWeightString('ERR', 'GALLAGHER')).toBeNull();
    expect(parseWeightString('982000123456789', 'OUTRO')).toBeNull();
  });
});

describe('marca "Outro" com expressão configurável (amostras sintéticas)', () => {
  it('sem configuração: primeiro número de 2 a 4 dígitos', () => {
    expect(parseWeightString('ST,GS,  342.7,kg', 'OUTRO')).toBe(342.7);
  });

  it('separador vírgula, peso no 3º campo, kg', () => {
    const expr = { separador: ',', posicao: 3, unidade: 'KG' as const };
    expect(parseWeightString('ST,GS,  342.7,kg\r\n', 'OUTRO', expr)).toBe(342.7);
  });

  it('separador ponto-e-vírgula com vírgula decimal', () => {
    const expr = { separador: ';', posicao: 2, unidade: 'KG' as const };
    expect(parseWithCustomExpr('N;342,7;KG', expr)).toBe(342.7);
  });

  it('separador espaço (vários espaços contam como um)', () => {
    const expr = { separador: ' ', posicao: 2, unidade: 'KG' as const };
    expect(parseWithCustomExpr('PESO    412.5   kg', expr)).toBe(412.5);
  });

  it('linha toda (separador vazio) pega o primeiro número', () => {
    expect(parseWithCustomExpr('+0342.7kg', { separador: '', posicao: 1, unidade: 'KG' })).toBe(
      342.7
    );
  });

  it('converte gramas e libras para kg', () => {
    expect(parseWithCustomExpr('342700', { separador: '', posicao: 1, unidade: 'G' })).toBe(342.7);
    expect(parseWithCustomExpr('750', { separador: '', posicao: 1, unidade: 'LB' })).toBe(340.2);
  });

  it('posição inexistente ou fora da faixa devolve null', () => {
    expect(parseWithCustomExpr('A,B', { separador: ',', posicao: 5, unidade: 'KG' })).toBeNull();
    expect(parseWithCustomExpr('A,2', { separador: ',', posicao: 2, unidade: 'KG' })).toBeNull();
    expect(parseWithCustomExpr('', { separador: ',', posicao: 1, unidade: 'KG' })).toBeNull();
  });
});

describe('suporte do navegador', () => {
  it('avisa com o texto pedido quando falta recurso', () => {
    expect(avisoSuporteNavegador({ bluetooth: true, serial: true })).toBeNull();
    expect(avisoSuporteNavegador({ bluetooth: false, serial: false })).toContain(
      'Use Chrome ou Edge no computador ou Android'
    );
    expect(avisoSuporteNavegador({ bluetooth: false, serial: true })).toContain('Bluetooth');
    expect(avisoSuporteNavegador({ bluetooth: true, serial: false })).toContain('USB');
  });
});

describe('guarda por aparelho', () => {
  const memoria = () => {
    const m = new Map<string, string>();
    return {
      getItem: (k: string) => m.get(k) ?? null,
      setItem: (k: string, v: string) => void m.set(k, v),
    };
  };

  it('aparelho próprio vence o padrão; sem nada, null', () => {
    const st = memoria();
    expect(lerExprCustom(st, 'W20-1')).toBeNull();
    salvarExprCustom(st, null, { separador: ',', posicao: 2, unidade: 'KG' });
    salvarExprCustom(st, 'W20-1', { separador: ';', posicao: 1, unidade: 'G' });
    expect(lerExprCustom(st, 'W20-1')?.separador).toBe(';');
    expect(lerExprCustom(st, 'outro')?.separador).toBe(',');
  });

  it('ignora conteúdo corrompido', () => {
    const st = memoria();
    st.setItem('tauze_scale_custom_expr', '{ruim');
    expect(lerExprCustom(st, 'x')).toBeNull();
  });
});

describe('diagnóstico', () => {
  it('mostra bytes de controle e monta o texto para o suporte', () => {
    expect(linhaVisivel('\x02RW,0342.7,KG\r')).toBe('\\x02RW,0342.7,KG↵');
    const t = montarTextoSuporte({
      marca: 'OUTRO',
      conexao: 'Bluetooth',
      aparelho: 'XYZ',
      navegador: 'UA',
      expr: null,
      linhas: [
        { hora: '10:00:00', crua: 'ST,342.7', peso: 342.7 },
        { hora: '10:00:01', crua: '???', peso: null },
      ],
    });
    expect(t).toContain('342.7 kg');
    expect(t).toContain('não entendido');
    expect(t).toContain('Aparelho: XYZ');
  });
});
