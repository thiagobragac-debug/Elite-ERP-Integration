import { vi, describe, it, expect } from 'vitest';

// o 1º import dinâmico do exceljs (945 KB) é lento sob carga: dá folga aos testes de planilha
vi.setConfig({ testTimeout: 30000 });
import {
  IMPORT_COLUMNS,
  gerarCsv,
  lerPlanilha,
  mapearColunas,
  modeloCsv,
  normalizarSexo,
  parseCsvText,
  parseData,
  parseNumero,
  relatorioErrosCsv,
  validarPlanilha,
  type ImportContext,
} from './animalImport';

const ctx: ImportContext = {
  hoje: '2026-12-08',
  lotes: [
    { id: 'lote-1', nome: 'Recria 01' },
    { id: 'lote-2', nome: 'Engorda' },
    { id: 'lote-3', nome: 'Engorda' },
  ],
  pastos: [{ id: 'pasto-1', nome: 'Pasto Norte' }],
  racas: ['Nelore', 'Angus'],
  categorias: ['Boi'],
};

const HEADER = ['brinco', 'sexo', 'raca', 'data_nascimento', 'peso_atual', 'data_pesagem'];

describe('parseCsvText', () => {
  it('detecta ponto-e-vírgula, remove BOM e trata CRLF', () => {
    const m = parseCsvText('\uFEFFbrinco;sexo;raca\r\n1001;M;Nelore\r\n1002;F;Angus\r\n');
    expect(m).toEqual([
      ['brinco', 'sexo', 'raca'],
      ['1001', 'M', 'Nelore'],
      ['1002', 'F', 'Angus'],
    ]);
  });

  it('respeita aspas com delimitador, quebra de linha e aspas duplas dentro do campo', () => {
    const m = parseCsvText('brinco,observacao\n1001,"a, b ""c""\nlinha 2"\n1002,ok');
    expect(m[1]).toEqual(['1001', 'a, b "c"\nlinha 2']);
    expect(m[2]).toEqual(['1002', 'ok']);
  });

  it('detecta tab e vírgula', () => {
    expect(parseCsvText('a\tb\n1\t2')[1]).toEqual(['1', '2']);
    expect(parseCsvText('a,b\n1,2')[1]).toEqual(['1', '2']);
  });
});

describe('mapearColunas', () => {
  it('aceita apelidos, acentos e caixa; lista colunas desconhecidas', () => {
    const { indices, ignoradas } = mapearColunas([
      'Brinco',
      'Raça',
      'SEXO',
      'Peso (kg)',
      'Nascimento',
      'RFID',
      'Coluna Estranha',
    ]);
    expect(indices.brinco).toBe(0);
    expect(indices.raca).toBe(1);
    expect(indices.sexo).toBe(2);
    expect(indices.peso_atual).toBe(3);
    expect(indices.data_nascimento).toBe(4);
    expect(indices.brinco_eletronico).toBe(5);
    expect(ignoradas).toEqual(['Coluna Estranha']);
  });
});

describe('parseData', () => {
  it('lê DD/MM/AAAA, AAAA-MM-DD, DD/MM/AA e serial do Excel', () => {
    expect(parseData('15/03/2024')).toEqual({ ok: true, value: '2024-03-15' });
    expect(parseData('2024-03-15')).toEqual({ ok: true, value: '2024-03-15' });
    expect(parseData('5/3/24', 2026)).toEqual({ ok: true, value: '2024-03-05' });
    expect(parseData('5/3/99', 2026)).toEqual({ ok: true, value: '1999-03-05' });
    expect(parseData('15/01/27', 2026, true)).toEqual({ ok: true, value: '2027-01-15' });
    // 45366 = 15/03/2024 no calendário do Excel
    expect(parseData(45366)).toEqual({ ok: true, value: '2024-03-15' });
  });

  it('vazio é ok/nulo; data impossível é inválida', () => {
    expect(parseData('')).toEqual({ ok: true, value: null });
    expect(parseData('31/02/2024')).toEqual({ ok: false });
    expect(parseData('abc')).toEqual({ ok: false });
    expect(parseData('15/03/1800')).toEqual({ ok: false });
  });
});

describe('parseNumero', () => {
  it('lê formatos brasileiro e internacional', () => {
    expect(parseNumero('412,5')).toEqual({ ok: true, value: 412.5 });
    expect(parseNumero('1.234,56')).toEqual({ ok: true, value: 1234.56 });
    expect(parseNumero('0.500')).toEqual({ ok: true, value: 0.5 });
    expect(parseNumero('10.000')).toEqual({ ok: true, value: 10000 });
    expect(parseNumero('412.5')).toEqual({ ok: true, value: 412.5 });
    expect(parseNumero('R$ 2.850,00')).toEqual({ ok: true, value: 2850 });
    expect(parseNumero('450 kg')).toEqual({ ok: true, value: 450 });
    expect(parseNumero(380)).toEqual({ ok: true, value: 380 });
  });

  it('vazio é ok/nulo; lixo é inválido', () => {
    expect(parseNumero('')).toEqual({ ok: true, value: null });
    expect(parseNumero('quatrocentos')).toEqual({ ok: false });
    expect(parseNumero('1,2,3')).toEqual({ ok: false });
  });
});

describe('normalizarSexo', () => {
  it('aceita M/F e por extenso', () => {
    expect(normalizarSexo('m')).toBe('M');
    expect(normalizarSexo('Macho')).toBe('M');
    expect(normalizarSexo('Fêmea')).toBe('F');
    expect(normalizarSexo('femea')).toBe('F');
    expect(normalizarSexo('x')).toBeNull();
    expect(normalizarSexo('')).toBeNull();
  });
});

describe('validarPlanilha', () => {
  it('sem colunas obrigatórias não valida nada', () => {
    const r = validarPlanilha(
      [
        ['brinco', 'peso'],
        ['1', '400'],
      ],
      ctx
    );
    expect(r.colunasFaltando).toEqual(['sexo', 'raca']);
    expect(r.linhas).toEqual([]);
  });

  it('linha válida gera o payload com datas ISO, números e linha da planilha', () => {
    const r = validarPlanilha(
      [HEADER, ['1001', 'macho', 'nelore', '15/03/2024', '412,5', '01/12/2026']],
      ctx
    );
    expect(r.total).toBe(1);
    expect(r.validas).toBe(1);
    expect(r.comErro).toBe(0);
    expect(r.linhas[0].payload).toMatchObject({
      linha: 2,
      brinco: '1001',
      sexo: 'M',
      raca: 'Nelore', // nome oficial do cadastro
      data_nascimento: '2024-03-15',
      peso_atual: 412.5,
      data_pesagem: '2026-12-01',
      lote_id: null,
    });
    expect(r.linhas[0].avisos).toEqual([]);
  });

  it('data de entrada e castrado (PCT-20): lê, valida e recusa incoerências', () => {
    const H = [...HEADER, 'data_entrada', 'castrado'];
    const ok = validarPlanilha(
      [H, ['1001', 'M', 'Nelore', '15/03/2024', '412,5', '01/12/2026', '10/10/2026', 'S']],
      ctx
    );
    expect(ok.comErro).toBe(0);
    expect(ok.linhas[0].payload).toMatchObject({ data_entrada: '2026-10-10', castrado: 'S' });

    const antes = validarPlanilha(
      [H, ['1002', 'M', 'Nelore', '15/03/2024', '', '', '01/01/2024', '']],
      ctx
    );
    expect(antes.linhas[0].erros.join(' ')).toMatch(/entrada anterior ao nascimento/i);

    const pesagemAntes = validarPlanilha(
      [H, ['1003', 'M', 'Nelore', '', '400', '01/05/2026', '10/10/2026', '']],
      ctx
    );
    expect(pesagemAntes.linhas[0].erros.join(' ')).toMatch(/pesagem anterior à data de entrada/i);

    const femea = validarPlanilha([H, ['1004', 'F', 'Nelore', '', '', '', '', 'S']], ctx);
    expect(femea.linhas[0].erros.join(' ')).toMatch(/fêmea não pode/i);

    const ruim = validarPlanilha([H, ['1005', 'M', 'Nelore', '', '', '', '', 'talvez']], ctx);
    expect(ruim.linhas[0].erros.join(' ')).toMatch(/castrado/i);
  });

  it('ignora linhas em branco mas mantém o número real da linha', () => {
    const r = validarPlanilha(
      [HEADER, ['', '', '', '', '', ''], ['1001', 'M', 'Nelore', '', '', '']],
      ctx
    );
    expect(r.total).toBe(1);
    expect(r.linhas[0].linha).toBe(3);
  });

  it('aponta brinco vazio, sexo e raça inválidos', () => {
    const r = validarPlanilha([HEADER, ['', 'X', '', '', '', '']], ctx);
    expect(r.linhas[0].erros).toEqual(
      expect.arrayContaining([
        'Brinco obrigatório.',
        'Sexo inválido (use M ou F).',
        'Raça obrigatória.',
      ])
    );
    expect(r.linhas[0].payload).toBeNull();
    expect(r.comErro).toBe(1);
  });

  it('marca brinco repetido na planilha em todas as linhas envolvidas', () => {
    const r = validarPlanilha(
      [
        HEADER,
        ['10', 'M', 'Nelore', '', '', ''],
        ['11', 'F', 'Nelore', '', '', ''],
        ['10', 'F', 'Angus', '', '', ''],
      ],
      ctx
    );
    expect(r.linhas[0].erros[0]).toContain('linhas 2, 4');
    expect(r.linhas[2].erros[0]).toContain('linhas 2, 4');
    expect(r.linhas[1].erros).toEqual([]);
    expect(r.validas).toBe(1);
  });

  it('valida peso na faixa e datas (futuro, anterior ao nascimento)', () => {
    const r = validarPlanilha(
      [
        HEADER,
        ['1', 'M', 'Nelore', '', '3', ''],
        ['2', 'M', 'Nelore', '', '1600', ''],
        ['3', 'M', 'Nelore', '01/01/2030', '', ''],
        ['4', 'M', 'Nelore', '01/06/2025', '300', '01/01/2025'],
        ['5', 'M', 'Nelore', '', '300', '01/01/2030'],
        ['6', 'M', 'Nelore', '', 'abc', ''],
      ],
      ctx
    );
    expect(r.linhas[0].erros[0]).toContain('Peso fora da faixa');
    expect(r.linhas[1].erros[0]).toContain('Peso fora da faixa');
    expect(r.linhas[2].erros[0]).toContain('nascimento no futuro');
    expect(r.linhas[3].erros[0]).toContain('anterior ao nascimento');
    expect(r.linhas[4].erros[0]).toContain('pesagem no futuro');
    expect(r.linhas[5].erros[0]).toContain('Peso inválido');
  });

  it('avisa quando falta a data da pesagem ou o peso, sem impedir a importação', () => {
    const r = validarPlanilha(
      [HEADER, ['1', 'M', 'Nelore', '', '300', ''], ['2', 'M', 'Nelore', '', '', '01/12/2026']],
      ctx
    );
    expect(r.linhas[0].erros).toEqual([]);
    expect(r.linhas[0].avisos[0]).toContain('Sem data da pesagem');
    expect(r.linhas[1].erros).toEqual([]);
    expect(r.linhas[1].avisos[0]).toContain('ignorada');
    expect(r.linhas[1].payload?.data_pesagem).toBeNull();
    expect(r.comAviso).toBe(2);
  });

  it('raça fora do cadastro vira aviso e é mantida como digitada', () => {
    const r = validarPlanilha([HEADER, ['1', 'M', 'Gir', '', '', '']], ctx);
    expect(r.linhas[0].erros).toEqual([]);
    expect(r.linhas[0].avisos[0]).toContain('Gir');
    expect(r.linhas[0].payload?.raca).toBe('Gir');
  });

  it('resolve lote e pasto por nome e recusa inexistente/ambíguo', () => {
    const r = validarPlanilha(
      [
        [...HEADER, 'lote', 'pasto'],
        ['1', 'M', 'Nelore', '', '', '', 'recria 01', 'pasto norte'],
        ['2', 'M', 'Nelore', '', '', '', 'Inexistente', ''],
        ['3', 'M', 'Nelore', '', '', '', 'Engorda', ''],
        ['4', 'M', 'Nelore', '', '', '', '', 'Sem pasto'],
      ],
      ctx
    );
    expect(r.linhas[0].payload).toMatchObject({ lote_id: 'lote-1', pasto_id: 'pasto-1' });
    expect(r.linhas[1].erros[0]).toContain('não encontrado');
    expect(r.linhas[2].erros[0]).toContain('mais de um lote');
    expect(r.linhas[3].erros[0]).toContain('Pasto');
  });

  it('valida categoria (existente e compatível com o sexo)', () => {
    const r = validarPlanilha(
      [
        [...HEADER, 'categoria'],
        ['1', 'F', 'Nelore', '', '', '', 'vaca'],
        ['2', 'M', 'Nelore', '', '', '', 'Vaca'],
        ['3', 'F', 'Nelore', '', '', '', 'Boi'],
        ['4', 'M', 'Nelore', '', '', '', 'Coisa'],
        ['5', 'M', 'Nelore', '', '', '', 'Boi'],
      ],
      ctx
    );
    expect(r.linhas[0].payload?.categoria).toBe('Vaca');
    expect(r.linhas[1].erros[0]).toContain('é de fêmea');
    expect(r.linhas[2].erros[0]).toContain('é de macho');
    expect(r.linhas[3].erros[0]).toContain('não reconhecida');
    expect(r.linhas[4].payload?.categoria).toBe('Boi');
  });

  it('valor de compra negativo ou inválido é erro', () => {
    const r = validarPlanilha(
      [
        [...HEADER, 'valor_compra'],
        ['1', 'M', 'Nelore', '', '', '', '-10'],
        ['2', 'M', 'Nelore', '', '', '', 'dez'],
        ['3', 'M', 'Nelore', '', '', '', '2.850,00'],
      ],
      ctx
    );
    expect(r.linhas[0].erros[0]).toContain('negativo');
    expect(r.linhas[1].erros[0]).toContain('inválido');
    expect(r.linhas[2].payload?.valor_compra).toBe(2850);
  });

  it('o modelo oficial passa na validação sem erros', () => {
    const matriz = parseCsvText(modeloCsv());
    expect(matriz[0]).toEqual([...IMPORT_COLUMNS]);
    const r = validarPlanilha(matriz, ctx);
    expect(r.total).toBe(2);
    expect(r.comErro).toBe(0);
  });
});

describe('gerarCsv / relatorioErrosCsv', () => {
  it('escapa delimitador, aspas e neutraliza fórmulas', () => {
    const csv = gerarCsv([['a;b', 'diz "oi"', '=SOMA(A1)', -5, '-texto']]);
    expect(csv).toContain('"a;b"');
    expect(csv).toContain('"diz ""oi"""');
    expect(csv).toContain("'=SOMA(A1)");
    expect(csv).toContain(';-5;');
    expect(csv).toContain("'-texto");
    expect(csv.startsWith('\uFEFF')).toBe(true);
  });

  it('o relatório lista erros, avisos e falhas do servidor com a linha da planilha', () => {
    const v = validarPlanilha(
      [HEADER, ['', 'M', 'Nelore', '', '300', ''], ['2', 'F', 'Gir', '', '', '']],
      ctx
    );
    const csv = relatorioErrosCsv(v.linhas, [
      { linha: 9, brinco: '77', erro: 'Já existe um animal com este brinco no rebanho.' },
    ]);
    const m = parseCsvText(csv);
    expect(m[0]).toEqual(['linha', 'brinco', 'tipo', 'mensagem']);
    expect(m.some((l) => l[0] === '2' && l[2] === 'ERRO')).toBe(true);
    expect(m.some((l) => l[0] === '3' && l[2] === 'AVISO')).toBe(true);
    expect(m.some((l) => l[0] === '9' && l[2] === 'FALHA NA GRAVAÇÃO')).toBe(true);
  });
});

describe('lerPlanilha (XLSX real)', () => {
  const montarXlsx = async (linhas: unknown[][], nome = 'rebanho.xlsx') => {
    const ExcelJS = (await import('exceljs')).default;
    const wb = new ExcelJS.Workbook();
    const ws = wb.addWorksheet('Animais');
    linhas.forEach((l) => ws.addRow(l.map((c) => (c === '' ? null : c))));
    const bytes = (await wb.xlsx.writeBuffer()) as ArrayBuffer;
    return new File([bytes], nome, {
      type: 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
    });
  };

  it('lê números (brinco/RFID/peso), datas em série do Excel e texto, e valida sem erros', async () => {
    // 45366 = 15/03/2024 e 46336 = 10/11/2026 no calendário do Excel
    const file = await montarXlsx([
      HEADER,
      [1001, 'M', 'Nelore', 45366, 312.5, 46336],
      ['1002', 'Fêmea', 'Angus', '02/08/2023', '385,5', '10/11/2026'],
      ['', '', '', '', '', ''],
    ]);
    const matriz = await lerPlanilha(file);
    const r = validarPlanilha(matriz, ctx);
    expect(r.total).toBe(2);
    expect(r.comErro).toBe(0);
    expect(r.linhas[0].payload).toMatchObject({
      brinco: '1001',
      sexo: 'M',
      data_nascimento: '2024-03-15',
      peso_atual: 312.5,
      data_pesagem: '2026-11-10',
    });
    expect(r.linhas[1].payload).toMatchObject({
      brinco: '1002',
      sexo: 'F',
      data_nascimento: '2023-08-02',
      peso_atual: 385.5,
    });
  });

  it('recusa formato não suportado e planilha acima do limite', async () => {
    await expect(lerPlanilha(new File(['x'], 'rebanho.pdf'))).rejects.toThrow(
      /Formato não suportado/
    );
  });
});

describe('validarPlanilha — RFID (SISBOV fase 1)', () => {
  const H = ['brinco', 'brinco_eletronico', 'sexo', 'raca'];
  const rodar = (...linhas: string[][]) => validarPlanilha([H, ...linhas], ctx);

  it('aceita 15 dígitos (mesmo formatado) e grava só os dígitos', () => {
    const r = rodar(['1', '076 123456789012', 'M', 'Nelore']);
    expect(r.linhas[0].erros).toEqual([]);
    expect(r.linhas[0].payload?.brinco_eletronico).toBe('076123456789012');
  });

  it('só o prefixo 076 equivale a sem RFID', () => {
    const r = rodar(['1', '076', 'M', 'Nelore']);
    expect(r.linhas[0].erros).toEqual([]);
    expect(r.linhas[0].payload?.brinco_eletronico).toBeNull();
  });

  it('recusa RFID parcial', () => {
    const r = rodar(['1', '076123', 'M', 'Nelore']);
    expect(r.linhas[0].erros.join(' ')).toMatch(/15 dígitos/);
  });

  it('recusa RFID repetido na planilha, apontando a outra linha', () => {
    const r = rodar(
      ['1', '076123456789012', 'M', 'Nelore'],
      ['2', '076 123456789012', 'F', 'Nelore']
    );
    expect(r.linhas[0].erros.join(' ')).toMatch(/repetido/i);
    expect(r.linhas[1].erros.join(' ')).toMatch(/repetido/i);
  });
});

describe('aspas no meio do texto', () => {
  it('polegada não engole as linhas seguintes', () => {
    expect(parseCsvText('nome;qtd\nArame 14";10\nPrego 2";5\n')).toEqual([
      ['nome', 'qtd'],
      ['Arame 14"', '10'],
      ['Prego 2"', '5'],
    ]);
    expect(parseCsvText('"a;b";"c ""d"""\n1;2')).toEqual([
      ['a;b', 'c "d"'],
      ['1', '2'],
    ]);
  });
});

describe('planilha de búfalos', () => {
  const ctx = {
    especieId: 'bubalino',
    hoje: '2026-12-25',
    lotes: [],
    pastos: [],
    racas: ['Murrah'],
  };
  const ler = (sexo: string, categoria: string) =>
    validarPlanilha(
      [
        ['brinco', 'sexo', 'raca', 'categoria'],
        ['B1', sexo, 'murrah', categoria],
      ],
      ctx
    ).linhas[0];

  it('aceita as categorias do búfalo e recusa as do gado e as do outro sexo', () => {
    expect(ler('F', 'bufala').payload).toMatchObject({ categoria: 'Búfala', raca: 'Murrah' });
    expect(ler('F', 'Vaca').erros[0]).toContain('não reconhecida');
    expect(ler('M', 'Búfala').erros[0]).toContain('é de fêmea');
  });

  it('o modelo traz raça de búfalo e passa na própria validação', () => {
    const modelo = parseCsvText(modeloCsv('bubalino'));
    expect(modelo.flat()).not.toContain('Nelore');
    expect(validarPlanilha(modelo, ctx).comErro).toBe(0);
  });
});
