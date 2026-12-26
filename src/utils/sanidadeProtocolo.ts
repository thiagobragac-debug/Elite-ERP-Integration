import { tipoPadraoDaCategoria } from '../constants/sanidade';

/** Etapa de protocolo como a tela a monta (D0, D30...). */
interface EtapaProtocolo {
  day: number;
  product?: string | null;
  produto_id?: string | null;
  dose?: string | null;
  via?: string | null;
  tipo?: string | null;
  /** "Sem baixa de estoque": o produto não está no estoque; a carência é informada à mão. */
  sem_baixa?: boolean;
  carencia_abate_dias?: number | string | null;
}

export const carenciaValida = (v: unknown): boolean => {
  if (v === null || v === undefined || String(v).trim() === '') {
    return false;
  }
  const n = Number(v);
  return Number.isInteger(n) && n >= 0;
};

/**
 * SAN-04: toda etapa precisa do produto do estoque (carência, baixa e custo vêm dele) ou da marcação
 * explícita "sem baixa de estoque" com a carência de abate em dias. Devolve a mensagem do 1º problema, ou null.
 */
export function problemaNaEtapa(etapa: EtapaProtocolo): string | null {
  if (etapa.produto_id) {
    return null;
  }
  const nome = String(etapa.product || '').trim() || 'a etapa';
  if (!etapa.sem_baixa) {
    return `Dia ${etapa.day}: escolha o produto do estoque para ${nome} ou marque "sem baixa de estoque".`;
  }
  if (!carenciaValida(etapa.carencia_abate_dias)) {
    return `Dia ${etapa.day}: informe a carência de abate em dias (use 0 se não houver).`;
  }
  return null;
}

export function primeiroProblemaDoProtocolo(etapas: EtapaProtocolo[]): string | null {
  for (const e of etapas) {
    const p = problemaNaEtapa(e);
    if (p) {
      return p;
    }
  }
  return null;
}

/** Natureza da etapa: a escolhida, senão a padrão da categoria. */
export const tipoDaEtapa = (etapa: EtapaProtocolo, categoria?: string | null): string =>
  (etapa.tipo && String(etapa.tipo).trim()) || tipoPadraoDaCategoria(categoria);

/** Modelo de calendário sugerido (D-08): vem INATIVO e marcado para o veterinário revisar. */
interface ModeloCalendarioItem {
  nome: string;
  titulo_busca: string;
  tipo: string;
  categoria: string | null;
  sexo: 'M' | 'F' | null;
  idade_min_meses: number;
  idade_max_meses: number | null;
  intervalo_dias: number | null;
  obrigatoria: boolean;
}

export const OBS_MODELO = 'Sugestão — revisar com o veterinário antes de ativar.';

export const MODELOS_CALENDARIO: Record<
  'cria' | 'recria' | 'engorda' | 'tropa' | 'miudos',
  { rotulo: string; especies: string[]; itens: ModeloCalendarioItem[] }
> = {
  // Vermífugo fica de fora: em ovinos e caprinos ele vai pela nota de anemia (Vermes e anemia), não por data.
  miudos: {
    rotulo: 'Ovinos e caprinos',
    especies: ['ovino', 'caprino'],
    itens: [
      {
        nome: 'Clostridioses — filhotes',
        titulo_busca: 'clostrid',
        tipo: 'vacina',
        categoria: null,
        sexo: null,
        idade_min_meses: 2,
        idade_max_meses: 6,
        intervalo_dias: 30,
        obrigatoria: false,
      },
      {
        nome: 'Clostridioses — reforço anual',
        titulo_busca: 'clostrid',
        tipo: 'vacina',
        categoria: null,
        sexo: null,
        idade_min_meses: 7,
        idade_max_meses: null,
        intervalo_dias: 365,
        obrigatoria: false,
      },
      {
        nome: 'Linfadenite (mal-do-caroço) — anual',
        titulo_busca: 'linfadenite',
        tipo: 'vacina',
        categoria: null,
        sexo: null,
        idade_min_meses: 3,
        idade_max_meses: null,
        intervalo_dias: 365,
        obrigatoria: false,
      },
      {
        nome: 'Raiva — anual, onde há risco',
        titulo_busca: 'raiva',
        tipo: 'vacina',
        categoria: null,
        sexo: null,
        idade_min_meses: 4,
        idade_max_meses: null,
        intervalo_dias: 365,
        obrigatoria: false,
      },
    ],
  },
  tropa: {
    rotulo: 'Tropa (cavalos, muares e jumentos)',
    especies: ['equino'],
    itens: [
      {
        nome: 'Raiva — anual',
        titulo_busca: 'raiva',
        tipo: 'vacina',
        categoria: null,
        sexo: null,
        idade_min_meses: 4,
        idade_max_meses: null,
        intervalo_dias: 365,
        obrigatoria: false,
      },
      {
        nome: 'Tétano e encefalomielite — anual',
        titulo_busca: 'encefalo',
        tipo: 'vacina',
        categoria: null,
        sexo: null,
        idade_min_meses: 4,
        idade_max_meses: null,
        intervalo_dias: 365,
        obrigatoria: false,
      },
      {
        nome: 'Influenza equina — a cada 6 meses',
        titulo_busca: 'influenza',
        tipo: 'vacina',
        categoria: null,
        sexo: null,
        idade_min_meses: 4,
        idade_max_meses: null,
        intervalo_dias: 180,
        obrigatoria: false,
      },
      {
        nome: 'Garrotilho — anual',
        titulo_busca: 'garrotilho',
        tipo: 'vacina',
        categoria: null,
        sexo: null,
        idade_min_meses: 4,
        idade_max_meses: null,
        intervalo_dias: 365,
        obrigatoria: false,
      },
      {
        nome: 'Vermifugação — a cada 3 meses',
        titulo_busca: 'vermif',
        tipo: 'vermifugo',
        categoria: null,
        sexo: null,
        idade_min_meses: 2,
        idade_max_meses: null,
        intervalo_dias: 90,
        obrigatoria: false,
      },
      {
        nome: 'Exame de anemia infecciosa (AIE) — transporte',
        titulo_busca: 'anemia infecciosa',
        tipo: 'exame',
        categoria: null,
        sexo: null,
        idade_min_meses: 6,
        idade_max_meses: null,
        intervalo_dias: 60,
        obrigatoria: false,
      },
      {
        nome: 'Exame de mormo — transporte',
        titulo_busca: 'mormo',
        tipo: 'exame',
        categoria: null,
        sexo: null,
        idade_min_meses: 6,
        idade_max_meses: null,
        intervalo_dias: 60,
        obrigatoria: false,
      },
      {
        nome: 'Casqueamento e ferrageamento',
        titulo_busca: 'casque',
        tipo: 'casco',
        categoria: null,
        sexo: null,
        idade_min_meses: 6,
        idade_max_meses: null,
        intervalo_dias: 45,
        obrigatoria: false,
      },
      {
        nome: 'Dentes — revisão anual',
        titulo_busca: 'dente',
        tipo: 'dentes',
        categoria: null,
        sexo: null,
        idade_min_meses: 24,
        idade_max_meses: null,
        intervalo_dias: 365,
        obrigatoria: false,
      },
    ],
  },
  cria: {
    rotulo: 'Cria (bezerros e matrizes)',
    especies: ['bovino', 'bubalino'],
    itens: [
      {
        nome: 'Clostridioses — bezerros',
        titulo_busca: 'clostrid',
        tipo: 'vacina',
        categoria: null,
        sexo: null,
        idade_min_meses: 2,
        idade_max_meses: 6,
        intervalo_dias: 30,
        obrigatoria: false,
      },
      {
        nome: 'Brucelose — bezerras',
        titulo_busca: 'brucelose',
        tipo: 'vacina',
        categoria: null,
        sexo: 'F',
        idade_min_meses: 3,
        idade_max_meses: 8,
        intervalo_dias: null,
        obrigatoria: false,
      },
      {
        nome: 'Vermifugação — desmama',
        titulo_busca: 'vermif',
        tipo: 'vermifugo',
        categoria: null,
        sexo: null,
        idade_min_meses: 6,
        idade_max_meses: 9,
        intervalo_dias: null,
        obrigatoria: false,
      },
      {
        nome: 'Reforço anual — matrizes',
        titulo_busca: 'reforco anual',
        tipo: 'vacina',
        categoria: null,
        sexo: 'F',
        idade_min_meses: 24,
        idade_max_meses: null,
        intervalo_dias: 365,
        obrigatoria: false,
      },
    ],
  },
  recria: {
    rotulo: 'Recria',
    especies: ['bovino', 'bubalino'],
    itens: [
      {
        nome: 'Vermifugação estratégica — recria',
        titulo_busca: 'vermif',
        tipo: 'vermifugo',
        categoria: null,
        sexo: null,
        idade_min_meses: 9,
        idade_max_meses: 24,
        intervalo_dias: 90,
        obrigatoria: false,
      },
      {
        nome: 'Clostridioses — reforço anual',
        titulo_busca: 'clostrid',
        tipo: 'vacina',
        categoria: null,
        sexo: null,
        idade_min_meses: 9,
        idade_max_meses: null,
        intervalo_dias: 365,
        obrigatoria: false,
      },
      {
        nome: 'Raiva — anual',
        titulo_busca: 'raiva',
        tipo: 'vacina',
        categoria: null,
        sexo: null,
        idade_min_meses: 6,
        idade_max_meses: null,
        intervalo_dias: 365,
        obrigatoria: false,
      },
    ],
  },
  engorda: {
    rotulo: 'Engorda / confinamento',
    especies: ['bovino', 'bubalino'],
    itens: [
      {
        nome: 'Vermifugação na entrada',
        titulo_busca: 'vermif',
        tipo: 'vermifugo',
        categoria: null,
        sexo: null,
        idade_min_meses: 0,
        idade_max_meses: null,
        intervalo_dias: 120,
        obrigatoria: false,
      },
      {
        nome: 'Clostridioses — entrada',
        titulo_busca: 'clostrid',
        tipo: 'vacina',
        categoria: null,
        sexo: null,
        idade_min_meses: 0,
        idade_max_meses: null,
        intervalo_dias: 365,
        obrigatoria: false,
      },
      {
        nome: 'Respiratória — entrada',
        titulo_busca: 'respirat',
        tipo: 'vacina',
        categoria: null,
        sexo: null,
        idade_min_meses: 0,
        idade_max_meses: null,
        intervalo_dias: 365,
        obrigatoria: false,
      },
    ],
  },
};
