// PCT-02 · SAAS-09 — textos e tipos da troca de plano. O cálculo (pro rata, excedentes, vigência) vem do servidor
// (fn_saas_calcular_troca_plano via Edge Function saas-change-plan com dry_run); aqui só se transforma em frase.

export type TipoTroca = 'upgrade' | 'downgrade' | 'inicio' | 'manter';

export interface Excedente {
  recurso: 'animais' | 'usuarios' | 'fazendas' | string;
  uso: number;
  limite: number;
  /** Só nas criações que não são gado: qual delas passou do limite. */
  criacao?: string;
  nome?: string;
}

export interface SimulacaoTroca {
  tipo: TipoTroca;
  plano_atual: string | null;
  plano_novo: string;
  valor_agora: number;
  valor_proximo_ciclo: number;
  /** SAAS-17: só no início de ciclo. Desconto da campanha em reais (0 = sem campanha) e o preço antes dele. */
  desconto?: number;
  valor_cheio?: number;
  campanha?: {
    id: string;
    nome: string;
    percentual: number;
    duracao_meses: number;
    ciclos: number;
  } | null;
  vigencia: string | null;
  dias_restantes: number | null;
  dias_ciclo: number | null;
  piso_aplicado: boolean;
  excedentes: Excedente[];
  bloqueio: string | null;
  troca_agendada: { plano: string; em: string } | null;
  /** Cupom digitado que não vale: texto pronto para o cliente (NULL = vale ou nada foi digitado). */
  cupom_mensagem?: string | null;
}

const RECURSO: Record<string, { singular: string; plural: string }> = {
  animais: { singular: 'animal', plural: 'animais' },
  usuarios: { singular: 'usuário', plural: 'usuários' },
  fazendas: { singular: 'fazenda', plural: 'fazendas' },
};

export const formatarReais = (v: number) =>
  Number(v).toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' });

const numero = (v: number) => Number(v).toLocaleString('pt-BR');

/** "Você tem 2.140 animais; o plano permite 500." */
export function rotuloExcedente(e: Excedente): string {
  const nome = RECURSO[e.recurso] ?? { singular: e.recurso, plural: e.recurso };
  const uso = `${numero(e.uso)} ${e.uso === 1 ? nome.singular : nome.plural}`;
  if (e.nome) {
    return e.limite > 0
      ? `Você tem ${uso} em ${e.nome}; o plano permite ${numero(e.limite)}.`
      : `Você tem ${uso} em ${e.nome}; o plano não inclui esta criação.`;
  }
  return `Você tem ${uso}; o plano permite ${numero(e.limite)}.`;
}

/** dd/mm/aaaa em horário de Brasília (a virada do ciclo é uma data, não um instante). */
export function dataCurta(iso: string | null | undefined): string {
  if (!iso) {
    return '';
  }
  const d = new Date(iso);
  if (Number.isNaN(d.getTime())) {
    return '';
  }
  return d.toLocaleDateString('pt-BR', { timeZone: 'America/Sao_Paulo' });
}

export interface TextoDaTroca {
  titulo: string;
  linhas: string[];
  /** false: a tela só mostra o motivo, sem botão de confirmar */
  podeConfirmar: boolean;
  rotuloConfirmar: string;
}

/** Início de ciclo: cobrança cheia ou com desconto da campanha (SAAS-17), sempre dizendo quanto vem depois. */
function linhasDoInicio(s: SimulacaoTroca): string[] {
  const linhas: string[] = [];
  if (s.campanha && Number(s.desconto) > 0) {
    linhas.push(
      `Desconto da campanha ${s.campanha.nome}: −${formatarReais(Number(s.desconto))} (${formatarReais(Number(s.valor_cheio))} sem desconto).`
    );
    linhas.push(
      `Cobrança de ${formatarReais(s.valor_agora)}, que começa um novo ciclo de assinatura.`
    );
    linhas.push(
      s.campanha.ciclos > 1
        ? `O desconto vale por ${s.campanha.duracao_meses} meses; depois a cobrança volta a ${formatarReais(Number(s.valor_cheio))}.`
        : `O desconto vale só nesta cobrança; a seguinte será de ${formatarReais(s.valor_proximo_ciclo)}.`
    );
  } else {
    linhas.push(
      `Cobrança de ${formatarReais(s.valor_agora)}, que começa um novo ciclo de assinatura.`
    );
  }
  linhas.push(`O ${s.plano_novo} vale assim que o pagamento for confirmado.`);
  return linhas;
}

/** O que a confirmação diz ao cliente, conforme o tipo de troca. */
export function textoDaTroca(s: SimulacaoTroca): TextoDaTroca {
  if (s.bloqueio) {
    return {
      titulo: 'Não dá para trocar agora',
      linhas: [s.bloqueio],
      podeConfirmar: false,
      rotuloConfirmar: '',
    };
  }
  if (s.excedentes.length > 0) {
    return {
      titulo: `O ${s.plano_novo} não comporta o seu uso atual`,
      linhas: [...s.excedentes.map(rotuloExcedente), 'Reduza esses itens e tente de novo.'],
      podeConfirmar: false,
      rotuloConfirmar: '',
    };
  }
  switch (s.tipo) {
    case 'upgrade': {
      const linhas = [
        s.dias_restantes && s.dias_ciclo
          ? `Você paga agora ${formatarReais(s.valor_agora)}, a diferença proporcional aos ${s.dias_restantes} dias que faltam do ciclo atual.`
          : `Você paga agora ${formatarReais(s.valor_agora)}, a diferença proporcional do ciclo atual.`,
        `O ${s.plano_novo} vale assim que o pagamento for confirmado, sem mudar a data da sua renovação.`,
        `A partir do próximo ciclo a cobrança é de ${formatarReais(s.valor_proximo_ciclo)}.`,
      ];
      if (s.piso_aplicado) {
        linhas.push('Valor mínimo de cobrança aplicado.');
      }
      return {
        titulo: `Subir para o ${s.plano_novo}`,
        linhas,
        podeConfirmar: true,
        rotuloConfirmar: 'Continuar para o pagamento',
      };
    }
    case 'downgrade':
      return {
        titulo: `Mudar para o ${s.plano_novo}`,
        linhas: [
          'Sem cobrança agora e sem crédito pelo tempo que sobra.',
          `Você continua no ${s.plano_atual ?? 'plano atual'} até ${dataCurta(s.vigencia)}; o ${s.plano_novo} vale a partir de ${dataCurta(s.vigencia)}.`,
          `A cobrança seguinte será de ${formatarReais(s.valor_proximo_ciclo)}.`,
        ],
        podeConfirmar: true,
        rotuloConfirmar: 'Agendar a troca',
      };
    case 'inicio':
      return {
        titulo: `Assinar o ${s.plano_novo}`,
        linhas: linhasDoInicio(s),
        podeConfirmar: true,
        rotuloConfirmar: 'Continuar para o pagamento',
      };
    default:
      return s.troca_agendada
        ? {
            titulo: `Manter o ${s.plano_novo}`,
            linhas: [
              `Hoje há uma troca para o ${s.troca_agendada.plano} agendada para ${dataCurta(s.troca_agendada.em)}.`,
              'Ao manter este plano, a troca é cancelada.',
            ],
            podeConfirmar: true,
            rotuloConfirmar: 'Cancelar a troca agendada',
          }
        : {
            titulo: 'Este já é o seu plano',
            linhas: [],
            podeConfirmar: false,
            rotuloConfirmar: '',
          };
  }
}

/** Limites do plano como aparecem no cartão: 0 = ilimitado. */
export function limitesDoPlano(p: {
  users_limit?: number | null;
  animals_limit?: number | null;
  farms_limit?: number | null;
}): string[] {
  const f = (n: number | null | undefined, um: string, varios: string) =>
    !n || n <= 0 ? `sem limite de ${varios}` : `até ${numero(n)} ${n === 1 ? um : varios}`;
  return [
    f(p.users_limit, 'usuário', 'usuários'),
    f(p.animals_limit, 'animal', 'animais'),
    f(p.farms_limit, 'fazenda', 'fazendas'),
  ];
}
