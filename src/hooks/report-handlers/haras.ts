/** Relatórios do Haras: a estação para a reunião com o veterinário, o plantel e o que falta enviar à associação. */
import { supabase } from '../../lib/supabase';
import { buscarAcompanhamento } from '../../lib/harasControle';
import { buscarPaisDosCavalos, type PaiOuMae } from '../../pages/Haras/usePlantel';
import type { ColunaRelatorio, ReportHandler } from '../../types/reports';
import { soDaEspecie } from '../../constants/especies';
import { calculateIdadeMeses } from '../../utils/animalUtils';
import { getTodayStr, somarDiasData } from '../../utils/date';
import {
  diasEntre,
  idadeEmTexto,
  nomeDoPapel,
  papelDoCavalo,
  passoDaEgua,
  passoDaPrenhez,
  SITUACAO_DA_EGUA,
  type EguaPrenhe,
} from '../../utils/haras';
import {
  contasDosPrazos,
  codigosPorExtenso,
  linhasPendentes,
  type RegistrosDoHaras,
} from '../../utils/harasRegistros';
import { fetchAllRows } from '../../utils/supabasePaging';
import { br, cartao, comFalhas, num, paginado, semAcento } from './base';

/* eslint-disable @typescript-eslint/no-explicit-any */
const coluna = (header: string, accessor: string): ColunaRelatorio => ({
  header,
  accessor,
  align: 'left',
});
const NADA = '---';

interface ResumoDaEstacao {
  inicio: string;
  cobertas: number;
  ciclos: number;
  prenhes: number;
  prenhezes: number;
}

export const estacaoDoHaras: ReportHandler = async (
  _tenantId,
  fazendaId,
  page = 1,
  pageSize = 20,
  filters = {}
) => {
  const hoje = getTodayStr();
  const fazenda = { p_fazenda: fazendaId || null };
  const [abertas, prenhes, resumo] = await Promise.all([
    buscarAcompanhamento(fazendaId || null),
    supabase.rpc('haras_prenhezes', fazenda),
    supabase.rpc('haras_reproducao_resumo', fazenda),
  ]);
  // sem uma das listas o relatório sairia pela metade
  const erro = abertas.error ?? prenhes.error;
  if (erro) {
    throw erro;
  }
  const busca = semAcento(filters.searchTerm);
  const linhas = [
    ...((prenhes.data ?? []) as unknown as EguaPrenhe[]).map((p) => ({
      egua: p.nome,
      papel: nomeDoPapel(p.papel, 'F'),
      situacao: 'Prenhe',
      garanhao: p.garanhao_nome || NADA,
      inicio: p.dia_zero ? `${diasEntre(p.dia_zero, hoje)} dias de prenhez` : 'Sem data de início',
      exame: br(p.ultimo_exame),
      parto: br(p.parto_previsto),
      passo: passoDaPrenhez(p, hoje).texto,
      ordem: p.parto_previsto ?? '9999',
    })),
    ...(abertas.data?.[0]?.eguas ?? []).map((e) => ({
      egua: e.nome,
      papel: nomeDoPapel(e.papel, 'F'),
      situacao: e.cobertura_data ? 'Coberta' : e.ativa ? 'Em controle' : 'Parada',
      garanhao: e.garanhao_nome || NADA,
      inicio: e.cobertura_data ? `Coberta em ${br(e.cobertura_data)}` : NADA,
      exame: br(e.controle_data),
      parto: NADA,
      passo: (e.ativa && passoDaEgua(e, hoje)?.texto) || NADA,
      ordem: e.cobertura_data ? '99991' : e.ativa ? '99992' : '99993',
    })),
  ]
    .filter((l) => !busca || semAcento(`${l.egua} ${l.garanhao}`).includes(busca))
    .sort((a, b) => a.ordem.localeCompare(b.ordem) || a.egua.localeCompare(b.egua, 'pt-BR'));

  const r = resumo.data as unknown as ResumoDaEstacao | null;
  return comFalhas(
    paginado(linhas, page, pageSize, {
      columns: [
        coluna('Égua', 'egua'),
        coluna('Função', 'papel'),
        coluna('Situação', 'situacao'),
        coluna('Garanhão', 'garanhao'),
        coluna('Cobertura ou prenhez', 'inicio'),
        coluna('Último exame', 'exame'),
        coluna('Parto previsto', 'parto'),
        coluna('Próximo passo', 'passo'),
      ],
      stats: [
        cartao('Éguas cobertas', num(r?.cobertas ?? 0), 'Na estação'),
        cartao(
          'Prenhes na estação',
          num(r?.prenhes ?? 0),
          r && r.cobertas > 0
            ? `${num((100 * r.prenhes) / r.cobertas)}% das cobertas`
            : 'Sem coberturas na estação'
        ),
        cartao(
          'Coberturas por prenhez',
          r && r.prenhezes > 0 ? num(r.ciclos / r.prenhezes, 1, 1) : NADA,
          'Cada cio coberto que já teve resultado'
        ),
      ],
      meta: { periodo: r ? `Estação de ${br(r.inicio)} a ${br(hoje)}` : `Posição em ${br(hoje)}` },
    }),
    [
      {
        falhou: resumo.error,
        oQue: 'os números da estação',
        cartoes: ['Éguas cobertas', 'Prenhes na estação', 'Coberturas por prenhez'],
      },
    ]
  );
};

const NO_PLANTEL = ['ATIVO', 'QUARENTENA', 'EM_EMBARQUE', 'EM_TRANSITO'];

export const plantelDoHaras: ReportHandler = async (
  tenantId,
  fazendaId,
  page = 1,
  pageSize = 20,
  filters = {}
) => {
  const hoje = getTodayStr();
  const todos = await fetchAllRows<any>((de, ate) => {
    let q = soDaEspecie(
      supabase
        .from('vw_animais_metricas_dashboard')
        .select('*')
        .eq('tenant_id', tenantId)
        .in('status', NO_PLANTEL),
      'equino'
    );
    if (fazendaId) {
      q = q.eq('fazenda_id', fazendaId);
    }
    return q.order('nome').order('id').range(de, ate) as any;
  });
  const papelDe = (a: any) =>
    a.haras_papel_atual ?? papelDoCavalo(a, calculateIdadeMeses(a.data_nascimento));
  const busca = semAcento(filters.searchTerm);
  // a tropa de trabalho não é plantel, a não ser que a pessoa peça
  const papel = filters.papel ? String(filters.papel) : null;
  const animais = todos.filter((a) => {
    const p = papelDe(a);
    return (
      (papel ? p === papel : p !== 'lida') &&
      (!busca ||
        semAcento(`${a.nome} ${a.brinco} ${a.raca} ${a.registro_associacao}`).includes(busca))
    );
  });
  let pais = new Map<string, { P?: PaiOuMae; M?: PaiOuMae }>();
  let semPais: unknown = null;
  try {
    pais = await buscarPaisDosCavalos(animais.map((a) => a.id));
  } catch (e) {
    semPais = e;
  }
  const situacao = (a: any) =>
    (a.sexo === 'F' && SITUACAO_DA_EGUA[a.situacao_reprodutiva]?.texto) || 'Ativo';
  const quantos = (...papeis: string[]) =>
    animais.filter((a) => papeis.includes(papelDe(a))).length;
  // receptora só carrega o embrião; a Lida não vai a registro
  const precisam = animais.filter((a) => !['receptora', 'lida'].includes(papelDe(a)));
  const registrados = precisam.filter((a) => a.registro_associacao?.trim()).length;

  return comFalhas(
    paginado(
      animais.map((a) => ({
        animal: a.nome || a.brinco,
        papel: nomeDoPapel(papelDe(a), a.sexo),
        raca: a.raca || NADA,
        idade: a.data_nascimento ? idadeEmTexto(calculateIdadeMeses(a.data_nascimento)) : NADA,
        registro: a.registro_associacao || NADA,
        pai: semPais ? NADA : pais.get(a.id)?.P?.nome || 'Não informado',
        mae: semPais ? NADA : pais.get(a.id)?.M?.nome || 'Não informada',
        dono: a.haras_dono || NADA,
        situacao: situacao(a),
      })),
      page,
      pageSize,
      {
        columns: [
          coluna('Animal', 'animal'),
          coluna('Função', 'papel'),
          coluna('Raça', 'raca'),
          coluna('Idade', 'idade'),
          coluna('Registro', 'registro'),
          coluna('Pai', 'pai'),
          coluna('Mãe', 'mae'),
          coluna('Dono', 'dono'),
          coluna('Situação', 'situacao'),
        ],
        stats: [
          cartao('Animais na lista', num(animais.length), `Posição em ${br(hoje)}`),
          cartao(
            'Éguas',
            num(quantos('doadora', 'matriz', 'receptora')),
            'Doadoras, matrizes e receptoras'
          ),
          cartao('Garanhões', num(quantos('garanhao')), 'Na lista'),
          cartao(
            'Com registro',
            num(registrados),
            precisam.length > 0 ? `de ${num(precisam.length)} que precisam` : 'Ninguém precisa'
          ),
        ],
        meta: { periodo: `Posição em ${br(hoje)}` },
      }
    ),
    [{ falhou: semPais, oQue: 'o pai e a mãe dos animais' }]
  );
};

export const pendenciasDoHaras: ReportHandler = async (
  _tenantId,
  fazendaId,
  page = 1,
  pageSize = 20,
  filters = {}
) => {
  const hoje = getTodayStr();
  const { data, error } = await supabase.rpc('haras_registros', { p_fazenda: fazendaId || null });
  if (error) {
    throw error;
  }
  const dados = data as unknown as RegistrosDoHaras;
  const busca = semAcento(filters.searchTerm);
  const envios = linhasPendentes(dados);
  // uma linha por animal: é a lista que vai para a associação
  const linhas = envios
    .flatMap((l) =>
      l.itens.map((p) => ({
        o_que: l.titulo,
        animal: p.compra_id ? `${codigosPorExtenso(p.embrioes)}, de ${p.nome}` : p.nome,
        registro: p.registro || NADA,
        associacao: l.associacao ?? 'A preencher',
        raca: l.raca,
        dia: br(p.dia),
        garanhao: p.garanhao || NADA,
        dono: p.dono || NADA,
        prazo: l.prazo ? br(l.prazo) : 'Não informado',
        faltam: !l.prazo
          ? NADA
          : l.prazo < hoje
            ? 'Vencido'
            : `${diasEntre(hoje, l.prazo)} dia${diasEntre(hoje, l.prazo) === 1 ? '' : 's'}`,
        ordem: l.prazo ?? '9999',
      }))
    )
    .filter(
      (l) => !busca || semAcento(`${l.animal} ${l.associacao} ${l.raca} ${l.dono}`).includes(busca)
    )
    .sort((a, b) => a.ordem.localeCompare(b.ordem) || a.animal.localeCompare(b.animal, 'pt-BR'));
  const c = contasDosPrazos(envios, hoje);
  return paginado(linhas, page, pageSize, {
    columns: [
      coluna('O que enviar', 'o_que'),
      coluna('Animal', 'animal'),
      coluna('Registro', 'registro'),
      coluna('Associação', 'associacao'),
      coluna('Nascimento ou cobertura', 'dia'),
      coluna('Garanhão', 'garanhao'),
      coluna('Dono', 'dono'),
      coluna('Prazo', 'prazo'),
      coluna('Faltam', 'faltam'),
    ],
    stats: [
      cartao('Fora do prazo', num(c.vencidos), 'Confira se a associação ainda aceita'),
      cartao('Vencem em 60 dias', num(c.vencem), `Até ${br(somarDiasData(hoje, 60))}`),
      cartao('Animais na lista', num(linhas.length), 'Um por linha'),
    ],
    meta: { periodo: `Posição em ${br(hoje)}` },
  });
};
