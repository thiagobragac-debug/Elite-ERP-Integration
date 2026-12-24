/**
 * Mapeia as linhas do banco (unidades, fazendas, contas_bancarias, lcdpr_terceiros,
 * lcdpr_lancamentos) para o modelo do builder do LCDPR.
 *
 * Todas as colunas do cadastro LCDPR criadas pela migration 20261209110000 são OPCIONAIS aqui:
 * enquanto a migration não for aplicada (ou o dado não estiver preenchido) o valor sai vazio e a
 * validação (validarLCDPR) aponta a pendência, sem quebrar a tela.
 */
import { concordar } from '../../../../lib/concordar';
import {
  soDigitos,
  type LCDPRConta,
  type LCDPRContador,
  type LCDPRDeclarante,
  type LCDPRImovel,
  type LCDPRInput,
  type LCDPRLancamento,
  type LCDPRTerceiro,
  type LCDPRTipoDoc,
  type LCDPRTipoExploracao,
  type LCDPRTipoLanc,
} from './lcdprFileBuilder';

// eslint-disable-next-line @typescript-eslint/no-explicit-any
export type Row = Record<string, any>;

/** Códigos de compensação (STR/BCB) usados só como SUGESTÃO quando o cadastro não traz o código. */
const BANCOS_CONHECIDOS: Array<[RegExp, string]> = [
  [/banco do brasil|\bbb\b/i, '001'],
  [/bradesco/i, '237'],
  [/ita[uú]/i, '341'],
  [/caixa econ/i, '104'],
  [/santander/i, '033'],
  [/sicoob|bancoob/i, '756'],
  [/sicredi/i, '748'],
  [/banco da amaz[oô]nia|basa/i, '003'],
  [/banco do nordeste|\bbnb\b/i, '004'],
  [/safra/i, '422'],
  [/\binter\b/i, '077'],
  [/nubank|nu pagamentos/i, '260'],
  [/btg/i, '208'],
  [/banrisul/i, '041'],
];

interface CodigoBanco {
  codigo: string;
  /** true quando foi deduzido do nome do banco (precisa de conferência) */
  inferido: boolean;
}

export const resolverCodigoBanco = (conta: Row): CodigoBanco => {
  const explicito = soDigitos(conta.codigo_banco);
  if (explicito.length === 3) {
    return { codigo: explicito, inferido: false };
  }
  const nome = String(conta.banco ?? '');
  const prefixo = nome.match(/^\s*(\d{3})\b/);
  if (prefixo) {
    return { codigo: prefixo[1], inferido: false };
  }
  const achado = BANCOS_CONHECIDOS.find(([re]) => re.test(nome));
  return achado ? { codigo: achado[1], inferido: true } : { codigo: '', inferido: false };
};

const ordenar = <T extends Row>(rows: T[]): T[] =>
  [...rows].sort(
    (a, b) =>
      String(a.created_at ?? '').localeCompare(String(b.created_at ?? '')) ||
      String(a.id ?? '').localeCompare(String(b.id ?? ''))
  );

const txt = (v: unknown): string => String(v ?? '').trim();

const ehCaixa = (c: Row) => String(c.tipo ?? '').toUpperCase() === 'CAIXA';

// ─── Declarante / contador ──────────────────────────────────────────────────────

export const derivarDeclarante = (unidade: Row | null): LCDPRDeclarante => {
  const u = unidade ?? {};
  const doc = soDigitos(u.cnpj || u.documento);
  const pessoaJuridica = doc.length === 14;
  const cpf = pessoaJuridica ? soDigitos(u.socio_cpf) : doc;
  const nome = pessoaJuridica ? txt(u.socio_nome) : txt(u.razao_social || u.nome);
  const sit = Number(u.socio_ind_sit_esp ?? 0);
  return {
    cpf,
    nome,
    indSitIniPer: 0,
    sitEspecial: ([0, 1, 2, 3].includes(sit) ? sit : 0) as 0 | 1 | 2 | 3,
    dtSitEsp: u.socio_dt_sit_esp ?? null,
    endereco: txt([u.tipo_logradouro, u.logradouro].filter(Boolean).join(' ')) || txt(u.endereco),
    numero: txt(u.numero),
    complemento: txt(u.complemento),
    bairro: txt(u.bairro),
    uf: txt(u.estado),
    codMun: soDigitos(u.cod_mun_ibge),
    cep: soDigitos(u.cep),
    telefone: soDigitos(u.socio_telefone || u.telefone),
    email: txt(u.socio_email || u.email),
  };
};

const derivarContador = (unidade: Row | null): LCDPRContador => {
  const u = unidade ?? {};
  return {
    nome: txt(u.contador_nome),
    cpfCnpj: soDigitos(u.contador_cpf),
    crc: txt(u.contador_crc),
    email: txt(u.contador_email),
    telefone: soDigitos(u.contador_telefone),
  };
};

// ─── Imóveis (0040/0045) ────────────────────────────────────────────────────────

const toTerceiro = (t: Row): LCDPRTerceiro => ({
  tipoContraparte: Number(t.tipo_contraparte) as LCDPRTerceiro['tipoContraparte'],
  cpfCnpj: soDigitos(t.cpf_cnpj),
  nome: txt(t.nome),
  percentual: Number(t.percentual) || 0,
});

/**
 * Código do imóvel: o gravado na fazenda (FIN-17, não muda ao excluir outra). Sem ele (atualização
 * pendente), a primeira posição livre na ordem de criação.
 */
export const mapearImoveis = (
  fazendas: Row[],
  terceiros: Row[]
): { imoveis: LCDPRImovel[]; codPorFazenda: Map<string, number>; avisos: string[] } => {
  const codPorFazenda = new Map<string, number>();
  const avisos: string[] = [];
  const usados = new Set(fazendas.map((f) => Number(f.lcdpr_cod_imovel) || 0));
  let livre = 0;
  const imoveis = ordenar(fazendas).map((f): LCDPRImovel => {
    let cod = Number(f.lcdpr_cod_imovel) || 0;
    if (!cod) {
      do {
        livre++;
      } while (usados.has(livre));
      cod = livre;
    }
    codPorFazenda.set(String(f.id), cod);
    const expl = Number(f.tipo_exploracao ?? 1);
    const endereco = txt(f.endereco);
    if (!endereco && txt(f.localizacao)) {
      avisos.push(`Imóvel "${txt(f.nome)}": usando "localização" como endereço; revise.`);
    }
    return {
      codImovel: cod,
      nome: txt(f.nome),
      codItr: soDigitos(f.nirf),
      caepf: soDigitos(f.lcdpr_caepf),
      inscrEstadual: soDigitos(f.ie_produtor),
      endereco: endereco || txt(f.localizacao),
      numero: txt(f.numero),
      complemento: txt(f.complemento),
      bairro: txt(f.bairro),
      uf: txt(f.uf),
      codMun: soDigitos(f.cod_mun_ibge),
      cep: soDigitos(f.cep),
      tipoExploracao: ([1, 2, 3, 4, 5, 6].includes(expl) ? expl : 1) as LCDPRTipoExploracao,
      participacao: f.participacao_pct == null ? 100 : Number(f.participacao_pct),
      terceiros: terceiros.filter((t) => String(t.fazenda_id) === String(f.id)).map(toTerceiro),
    };
  });
  return { imoveis, codPorFazenda, avisos };
};

// ─── Contas bancárias (0050) ────────────────────────────────────────────────────

const semDvAgencia = (ag: unknown): string => soDigitos(String(ag ?? '').split('-')[0]);

export const mapearContas = (
  contasBancarias: Row[]
): {
  contas: LCDPRConta[];
  codPorId: Map<string, string>;
  avisos: string[];
} => {
  const codPorId = new Map<string, string>();
  const avisos: string[] = [];
  const contas: LCDPRConta[] = [];
  // Código fixo do cadastro (G-05): não muda quando outra conta é criada ou excluída. Sem ele, a primeira posição livre.
  const usados = new Set(contasBancarias.map((c) => Number(c.lcdpr_cod_conta) || 0));
  let livre = 0;
  ordenar(contasBancarias).forEach((c) => {
    if (ehCaixa(c)) {
      codPorId.set(String(c.id), '000'); // pagamento em espécie
      return;
    }
    let cod = Number(c.lcdpr_cod_conta) || 0;
    if (!cod) {
      do {
        livre++;
      } while (usados.has(livre));
      cod = livre;
    }
    // O mesmo código vai na lista de contas (0050) e em cada lançamento (Q100).
    codPorId.set(String(c.id), String(cod).padStart(3, '0'));
    const banco = resolverCodigoBanco(c);
    if (banco.inferido) {
      avisos.push(
        `Conta "${txt(c.banco)}": código do banco ${banco.codigo} deduzido pelo nome; confirme no cadastro da conta.`
      );
    }
    contas.push({
      codConta: cod,
      banco: banco.codigo,
      nomeBanco: txt(c.banco).replace(/^\s*\d{3}\s*[-–.]?\s*/, ''),
      agencia: semDvAgencia(c.agencia),
      numConta: soDigitos(c.conta),
    });
  });
  return { contas, codPorId, avisos };
};

// ─── Lançamentos (Q100) ─────────────────────────────────────────────────────────

const tipoDocValido = (v: unknown): LCDPRTipoDoc => {
  const n = Number(v);
  return (n >= 1 && n <= 6 ? n : 6) as LCDPRTipoDoc;
};

/** `tipo_lanc` explícito prevalece quando coerente com R/D; senão deriva (R→1, D→2). */
export const tipoLancamento = (tipo: unknown, tipoLanc: unknown): LCDPRTipoLanc => {
  const n = Number(tipoLanc);
  if (tipo === 'R') {
    return n === 3 ? 3 : 1;
  }
  return 2;
};

interface MapeamentoParams {
  ano: number;
  unidade: Row | null;
  fazendas: Row[];
  contasBancarias: Row[];
  terceiros?: Row[];
  lancamentos: Row[];
}

interface MapeamentoResultado {
  input: LCDPRInput;
  avisos: string[];
  codPorFazenda: Map<string, number>;
  codPorConta: Map<string, string>;
}

export const montarLCDPRInput = (p: MapeamentoParams): MapeamentoResultado => {
  const {
    imoveis,
    codPorFazenda,
    avisos: avImoveis,
  } = mapearImoveis(p.fazendas, p.terceiros ?? []);
  const { contas, codPorId, avisos: avContas } = mapearContas(p.contasBancarias);
  const avisos = [...avImoveis, ...avContas];
  const codigosConta = new Set(contas.map((c) => String(c.codConta).padStart(3, '0')));

  let contasLegadas = 0;
  let semImovel = 0;

  const lancamentos: LCDPRLancamento[] = p.lancamentos.map((l) => {
    // Imóvel: a fazenda é a fonte da verdade; sem fazenda, só se houver um único imóvel.
    let codImovel = l.fazenda_id ? codPorFazenda.get(String(l.fazenda_id)) : undefined;
    if (codImovel == null) {
      const guardado = /^\d{1,3}$/.test(String(l.cod_imovel ?? '')) ? Number(l.cod_imovel) : NaN;
      if (imoveis.some((i) => i.codImovel === guardado)) {
        codImovel = guardado;
      } else if (imoveis.length === 1) {
        codImovel = imoveis[0].codImovel;
      } else {
        semImovel += 1;
        codImovel = 0; // inválido de propósito: a validação acusa
      }
    }

    // Conta: id da conta bancária -> código da conta no 0050; 000/999 literais; código já numérico.
    const bruto = String(l.cod_conta_bancaria ?? '999');
    let codConta = '999';
    if (codPorId.has(bruto)) {
      codConta = codPorId.get(bruto) as string;
    } else if (bruto === '000' || bruto === '999') {
      codConta = bruto;
    } else if (codigosConta.has(bruto.padStart(3, '0')) && /^\d{1,3}$/.test(bruto)) {
      codConta = bruto.padStart(3, '0');
    } else {
      contasLegadas += 1; // conta apagada/desconhecida: cai em numerário em trânsito
    }

    return {
      data: String(l.data_lancamento ?? '').slice(0, 10),
      codImovel,
      codConta,
      numDoc: txt(l.num_documento),
      tipoDoc: tipoDocValido(l.tipo_documento),
      hist: txt(l.descricao),
      idPartic: soDigitos(l.cpf_cnpj_participante),
      tipoLanc: tipoLancamento(l.tipo, l.tipo_lanc),
      valor: Number(l.valor) || 0,
    };
  });

  if (contasLegadas > 0) {
    avisos.push(
      concordar(
        `${contasLegadas} lançamento(s) apontam para uma conta que não existe mais e foram enviados como 999 (numerário em trânsito).`
      )
    );
  }
  if (semImovel > 0) {
    avisos.push(
      concordar(
        `${semImovel} lançamento(s) sem fazenda definida e há mais de um imóvel cadastrado.`
      )
    );
  }

  return {
    input: {
      anoCalendario: p.ano,
      formaApur: 1,
      declarante: derivarDeclarante(p.unidade),
      contador: derivarContador(p.unidade),
      imoveis,
      contas,
      lancamentos,
    },
    avisos,
    codPorFazenda,
    codPorConta: codPorId,
  };
};
