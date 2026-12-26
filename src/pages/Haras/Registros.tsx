import React, { useMemo, useState } from 'react';
import { Link, useSearchParams } from 'react-router-dom';
import toast from 'react-hot-toast';
import {
  CalendarCheck,
  Download,
  Dna,
  FileText,
  HeartPulse,
  Pencil,
  Plus,
  Search,
  Send,
  ShieldCheck,
  Undo2,
  Upload,
} from 'lucide-react';
import { TauzeStatCard } from '../../components/Cards/TauzeStatCard';
import { BotaoExportar, type FormatoExportacao } from '../../components/DataTable/BotaoExportar';
import { ModernTable } from '../../components/DataTable/ModernTable';
import { EmptyState } from '../../components/Feedback/EmptyState';
import { FalhaAoCarregar } from '../../components/Feedback/FalhaAoCarregar';
import { KPISkeleton } from '../../components/Feedback/Skeleton';
import { Breadcrumb } from '../../components/Navigation/Breadcrumb';
import { useConfirm } from '../../contexts/ConfirmContext';
import { usePermissions } from '../../hooks/usePermissions';
import { fichaDoAnimal } from '../../lib/criacaoDaRota';
import { formatDateBR, getTodayStr } from '../../utils/date';
import { diaCurto } from '../../utils/haras';
import {
  contasDosPrazos,
  detalheDoPrazo,
  linhasPendentes,
  NOME_DO_ENVIO,
  quemEnvia,
  seloDoPrazo,
  textoDaCobertura,
  textoDoPotro,
  type EnvioFeito,
  type LinhaPendente,
  type RegraDaRaca,
} from '../../utils/harasRegistros';
import { PainelDoDocumento } from './ArquivosDoCavalo';
import { exportarLista } from './exportarLista';
import { abrirArquivo } from './gravarArquivos';
import { PainelDoEnvio, PainelDosPrazos } from './PaineisDosRegistros';
import { PainelDoPapelDaCompra } from './PainelDoPapelDaCompra';
import { Celula, Selo } from './PecasDaReproducao';
import { NOME_DO_ARQUIVO } from './useFichaDoCavalo';
import {
  useAnimaisDaCriacao,
  useDocumentosDoPlantel,
  useGravarRegistro,
  useRegistros,
} from './useRegistrosDoHaras';

type Aba = 'PENDENCIAS' | 'ENVIADOS' | 'DOCUMENTOS' | 'PRAZOS';
const ABAS: [Aba, string][] = [
  ['PENDENCIAS', 'Pendências'],
  ['ENVIADOS', 'Enviados'],
  ['DOCUMENTOS', 'Documentos'],
  ['PRAZOS', 'Prazos por associação'],
];
const ESQUERDA = 'left' as const;
const NAO_CARREGOU = 'Não foi possível carregar';
const SEM_ASSOCIACAO = 'A preencher';

const BotaoDaLinha: React.FC<{
  titulo: string;
  icone: React.ReactNode;
  tom?: string;
  aoClicar: () => void;
}> = ({ titulo, icone, tom = 'info', aoClicar }) => (
  <button type="button" className={`action-dot ${tom}`} title={titulo} onClick={aoClicar}>
    {icone}
  </button>
);

const Indicadores: React.FC<{ linhas: LinhaPendente[] }> = ({ linhas }) => {
  const hoje = getTodayStr();
  const { data, isLoading } = useRegistros();
  if (isLoading) {
    return (
      <div className="next-gen-kpi-grid">
        {[0, 1, 2, 3].map((i) => (
          <KPISkeleton key={i} />
        ))}
      </div>
    );
  }
  const c = contasDosPrazos(linhas, hoje);
  const r = data?.resumo;
  const cobertura = c.proximaCobertura;
  const dosQuePrecisam = !r
    ? NAO_CARREGOU
    : r.precisam === 0
      ? 'Nenhum animal precisa de registro'
      : `de ${r.precisam} que precisam de registro`;
  return (
    <div className="next-gen-kpi-grid">
      <TauzeStatCard
        label="Vencem em 60 dias"
        value={data ? c.vencem : '---'}
        change={
          !data
            ? NAO_CARREGOU
            : c.vencidos > 0
              ? `e ${c.vencidos} fora do prazo`
              : c.primeiro
                ? `o primeiro em ${diaCurto(c.primeiro, hoje)}`
                : 'Nada a vencer'
        }
        icon={CalendarCheck}
        color="#b45309"
        periodLabel="Sem histórico"
      />
      <TauzeStatCard
        label="Registro em dia"
        value={r ? r.em_dia : '---'}
        change={dosQuePrecisam}
        subtitle="Conta garanhões, doadoras, matrizes e potros com registro ou com o pedido já enviado. Receptoras ficam de fora."
        icon={ShieldCheck}
        color="#166534"
        periodLabel="Sem histórico"
      />
      <TauzeStatCard
        label="Coberturas a comunicar"
        value={data ? c.coberturas : '---'}
        change={
          !data
            ? NAO_CARREGOU
            : c.coberturas === 0
              ? 'Nenhuma pendente'
              : !cobertura
                ? 'sem prazo informado para a raça'
                : cobertura.abre && cobertura.abre > hoje
                  ? `envio de ${diaCurto(cobertura.abre, hoje)} a ${diaCurto(cobertura.prazo!, hoje)}`
                  : `envio até ${diaCurto(cobertura.prazo!, hoje)}`
        }
        icon={HeartPulse}
        color="#1d4ed8"
        periodLabel="Sem histórico"
      />
      <TauzeStatCard
        label="Animais com DNA"
        value={r ? r.com_dna : '---'}
        change={dosQuePrecisam}
        subtitle="Conta quem tem o DNA guardado nos documentos da ficha."
        icon={Dna}
        color="#7c3aed"
        periodLabel="Sem histórico"
      />
    </div>
  );
};

/** Falta um papel de quem vendeu o embrião: aqui se anexa, não se envia. */
const pedePapel = (l: LinhaPendente) => l.tipo === 'laudo_compra' || l.tipo === 'nota_compra';

/** Raça sem prazo não gera aviso: a tela diz isso em vez de deixar parecer que está tudo em dia. */
const racasSemPrazo = (regras: RegraDaRaca[]) =>
  regras.filter((r) => r.no_plantel && !r.associacao);

export const Registros: React.FC = () => {
  const hoje = getTodayStr();
  const { can } = usePermissions();
  const { confirm } = useConfirm();
  const podeEditar = can('haras', 'write') && can('bovinocultura_animais', 'write');
  const [parametros, setParametros] = useSearchParams();
  const aba = ABAS.find(([id]) => id === parametros.get('tab'))?.[0] ?? 'PENDENCIAS';
  const [busca, setBusca] = useState('');
  const [envio, setEnvio] = useState<LinhaPendente | null>(null);
  const [prazos, setPrazos] = useState<{ regra?: RegraDaRaca } | null>(null);
  const [guardando, setGuardando] = useState(false);
  const { gravar } = useGravarRegistro();
  const { data, isLoading, isError, refetch } = useRegistros();
  const documentos = useDocumentosDoPlantel(aba === 'DOCUMENTOS');
  const { data: animais } = useAnimaisDaCriacao();
  const linhas = useMemo(() => (data ? linhasPendentes(data) : []), [data]);

  const termo = busca.trim().toLowerCase();
  const contem = (...textos: (string | null | undefined)[]) =>
    textos.some((t) => t?.toLowerCase().includes(termo));
  const pendentes = linhas.filter((l) =>
    contem(
      l.titulo,
      l.associacao,
      l.raca,
      ...l.itens.flatMap((i) => [i.nome, i.embrioes, i.fornecedor])
    )
  );
  const enviados = (data?.enviados ?? []).filter((e) =>
    contem(NOME_DO_ENVIO[e.tipo], e.nome, e.associacao, e.protocolo, e.embrioes)
  );
  const papeis = (documentos.data ?? []).filter((d) =>
    contem(NOME_DO_ARQUIVO[d.tipo], d.nome, d.animais?.nome, d.animais?.brinco)
  );
  const regras = (data?.regras ?? []).filter((r) => contem(r.raca, r.associacao));
  const semPrazo = racasSemPrazo(data?.regras ?? []);

  const exportar = (formato: FormatoExportacao) => {
    if (aba === 'PENDENCIAS') {
      exportarLista(
        formato,
        pendentes.flatMap((l) =>
          l.itens.map((i) => ({
            O_que_enviar: l.titulo,
            Animal: i.nome,
            Embrioes: i.embrioes ?? '',
            Dia: i.dia ? formatDateBR(i.dia) : '',
            Garanhao: i.garanhao ?? '',
            Associacao: l.associacao ?? '',
            Prazo: l.prazo ? formatDateBR(l.prazo) : '',
            Situacao: seloDoPrazo(l.prazo, hoje).texto,
          }))
        ),
        'registros_a_enviar',
        'Registros a enviar'
      );
    } else if (aba === 'ENVIADOS') {
      exportarLista(
        formato,
        enviados.map((e) => ({
          O_que_foi: NOME_DO_ENVIO[e.tipo],
          Animal: e.nome,
          Embrioes: e.embrioes ?? '',
          Associacao: e.associacao ?? '',
          Enviado_em: e.enviado_em ? formatDateBR(e.enviado_em) : 'Não vai enviar',
          Prazo: e.prazo ? formatDateBR(e.prazo) : '',
          Protocolo: e.protocolo ?? '',
          Observacao: e.observacao ?? '',
        })),
        'registros_enviados',
        'Registros enviados'
      );
    } else if (aba === 'DOCUMENTOS') {
      exportarLista(
        formato,
        papeis.map((d) => ({
          Animal: d.animais?.nome || d.animais?.brinco || '',
          Documento: d.nome,
          Tipo: NOME_DO_ARQUIVO[d.tipo],
          Data: d.data_documento ? formatDateBR(d.data_documento) : '',
          Guardado_em: formatDateBR(d.created_at),
        })),
        'documentos_do_haras',
        'Documentos do haras'
      );
    } else {
      exportarLista(
        formato,
        regras.map((r) => ({
          Raca: r.raca,
          Associacao: r.associacao ?? '',
          Comunicacao_de_cobertura: textoDaCobertura(r),
          Registro_do_potro: textoDoPotro(r),
          De_onde_vem: r.da_conta ? 'Informado por você' : (r.fonte ?? ''),
        })),
        'prazos_das_associacoes',
        'Prazos das associações'
      );
    }
  };
  const naAba = { PENDENCIAS: pendentes, ENVIADOS: enviados, DOCUMENTOS: papeis, PRAZOS: regras };

  const desfazer = async (e: EnvioFeito) => {
    if (
      await confirm({
        title: 'Desfazer este envio?',
        description: `${NOME_DO_ENVIO[e.tipo]} de ${e.nome} volta para as pendências.`,
        confirmText: 'Desfazer',
      })
    ) {
      await gravar('haras_registro_desfazer', { p_id: e.id }, 'Voltou para as pendências.');
    }
  };

  const vazio = (titulo: string, texto: string) =>
    isError ? (
      <FalhaAoCarregar oQue="os registros" aoTentar={refetch} />
    ) : termo ? (
      <EmptyState
        title="Nada com essa busca"
        description="Confira o texto ou apague a busca para ver tudo."
        icon={Search}
      />
    ) : (
      <EmptyState title={titulo} description={texto} icon={FileText} />
    );

  return (
    <div className="animate-slide-up">
      <header className="page-header">
        <div className="header-brand-group">
          <Breadcrumb paths={[{ label: 'Haras', href: '/haras/painel' }, { label: 'Registros' }]} />
          <h1 className="page-title">Registros</h1>
          <p className="page-subtitle">
            O que cada associação pede, com o prazo contado pelo sistema. Quem envia é você.
          </p>
        </div>
        {podeEditar && (
          <div className="page-actions">
            {aba === 'PRAZOS' ? (
              <button type="button" className="primary-btn" onClick={() => setPrazos({})}>
                <Plus size={18} />
                Informar outra raça
              </button>
            ) : (
              <button type="button" className="primary-btn" onClick={() => setGuardando(true)}>
                <Upload size={18} />
                Guardar documento
              </button>
            )}
          </div>
        )}
      </header>

      <Indicadores linhas={linhas} />

      <div className="tauze-controls-row">
        <div className="tauze-tab-group" role="group" aria-label="Partes dos registros">
          {ABAS.map(([id, nome]) => (
            <button
              key={id}
              type="button"
              className={`tauze-tab-item ${aba === id ? 'active' : ''}`}
              aria-pressed={aba === id}
              onClick={() => setParametros({ tab: id }, { replace: true })}
            >
              {nome}
            </button>
          ))}
        </div>
        <div className="tauze-search-wrapper">
          <Search size={18} className="s-icon" />
          <input
            type="text"
            className="tauze-search-input"
            placeholder={aba === 'PRAZOS' ? 'Buscar raça...' : 'Buscar animal ou associação...'}
            value={busca}
            onChange={(e) => setBusca(e.target.value)}
          />
        </div>
        <div className="tauze-filter-group">
          <BotaoExportar aoExportar={exportar} desabilitado={naAba[aba].length === 0} />
        </div>
      </div>

      <div className="management-content">
        {aba === 'PENDENCIAS' && (
          <>
            <ModernTable
              data={pendentes.map((l) => ({ ...l, id: l.chave }))}
              loading={isLoading}
              emptyState={vazio(
                'Nada a enviar',
                'Quando nasce um potro, uma égua é coberta ou um embrião é comprado, o que falta aparece aqui.'
              )}
              columns={[
                {
                  header: 'O que enviar',
                  align: ESQUERDA,
                  accessor: (l) => (
                    <Celula principal={<strong>{l.titulo}</strong>} apoio={l.apoio} />
                  ),
                },
                {
                  header: 'Animal ou embrião',
                  align: ESQUERDA,
                  accessor: (l) => <Celula {...quemEnvia(l, hoje)} />,
                },
                {
                  header: 'Associação',
                  align: ESQUERDA,
                  accessor: (l) => (
                    <Celula principal={l.associacao ?? SEM_ASSOCIACAO} apoio={l.raca} />
                  ),
                },
                {
                  header: 'Prazo',
                  align: ESQUERDA,
                  accessor: (l) => (
                    <Celula
                      principal={l.prazo ? formatDateBR(l.prazo) : 'Não informado'}
                      apoio={detalheDoPrazo(l, hoje)}
                    />
                  ),
                },
                {
                  header: 'Faltam',
                  align: ESQUERDA,
                  accessor: (l) => <Selo {...seloDoPrazo(l.prazo, hoje)} />,
                },
              ]}
              actions={
                podeEditar
                  ? (l) => (
                      <button
                        type="button"
                        className="glass-btn secondary haras-acao"
                        onClick={() => setEnvio(l)}
                      >
                        {pedePapel(l) ? <Upload size={16} /> : <Send size={16} />}
                        {pedePapel(l)
                          ? 'Anexar'
                          : l.tipo === 'cobertura_compra'
                            ? 'Já foi enviada'
                            : l.itens.length > 1
                              ? 'Ver lista'
                              : 'Marcar envio'}
                      </button>
                    )
                  : undefined
              }
            />
            {semPrazo.length > 0 && (
              <p className="haras-vazio">
                Sem prazo e sem aviso: {semPrazo.map((r) => r.raca).join(', ')}. Informe em Prazos
                por associação.
              </p>
            )}
          </>
        )}
        {aba === 'ENVIADOS' && (
          <ModernTable
            data={enviados}
            loading={isLoading}
            emptyState={vazio('Nenhum envio marcado', 'O que você marcar como enviado fica aqui.')}
            columns={[
              {
                header: 'O que foi',
                align: ESQUERDA,
                accessor: (e) => (
                  <Celula
                    principal={<strong>{NOME_DO_ENVIO[e.tipo]}</strong>}
                    apoio={e.observacao ?? undefined}
                  />
                ),
              },
              {
                header: 'Animal ou embrião',
                align: ESQUERDA,
                accessor: (e) => (
                  <Celula
                    principal={
                      e.animal_id ? (
                        <Link to={fichaDoAnimal(true, e.animal_id)}>{e.nome}</Link>
                      ) : (
                        e.nome
                      )
                    }
                    apoio={
                      e.embrioes ??
                      (e.dia
                        ? `${e.tipo === 'cobertura' ? 'cobertura' : 'nasceu'} em ${diaCurto(e.dia, hoje)}`
                        : undefined)
                    }
                  />
                ),
              },
              {
                header: 'Associação',
                align: ESQUERDA,
                accessor: (e) => e.associacao ?? 'Não informada',
              },
              {
                header: 'Enviado em',
                align: ESQUERDA,
                accessor: (e) =>
                  e.enviado_em ? (
                    <Celula
                      principal={formatDateBR(e.enviado_em)}
                      apoio={e.protocolo ? `protocolo ${e.protocolo}` : undefined}
                    />
                  ) : (
                    'Não vai enviar'
                  ),
              },
              {
                header: 'Situação',
                align: ESQUERDA,
                accessor: (e) =>
                  e.dispensado ? (
                    <Selo texto="Dispensado" tom="neutral" />
                  ) : e.tipo === 'nascimento' ? (
                    e.registro ? (
                      <Selo texto={`Registro ${e.registro}`} tom="active" />
                    ) : (
                      <Celula
                        principal={<Selo texto="Esperando o número" tom="info" />}
                        apoio="quando chegar, preencha na ficha"
                      />
                    )
                  ) : e.prazo && e.enviado_em && e.enviado_em > e.prazo ? (
                    <Selo texto="Fora do prazo" tom="warning" />
                  ) : (
                    <Selo texto="Enviado" tom="active" />
                  ),
              },
            ]}
            actions={
              podeEditar
                ? (e) => (
                    <div className="modern-actions">
                      <BotaoDaLinha
                        titulo="Desfazer o envio"
                        icone={<Undo2 size={18} />}
                        aoClicar={() => void desfazer(e)}
                      />
                    </div>
                  )
                : undefined
            }
          />
        )}
        {aba === 'DOCUMENTOS' && (
          <ModernTable
            data={papeis}
            loading={documentos.isLoading}
            emptyState={
              documentos.isError ? (
                <FalhaAoCarregar oQue="os documentos" aoTentar={documentos.refetch} />
              ) : (
                vazio(
                  'Nenhum documento guardado',
                  'Registro, DNA, exames, resenha e contratos de todo o plantel aparecem aqui.'
                )
              )
            }
            columns={[
              {
                header: 'Animal',
                align: ESQUERDA,
                accessor: (d) => (
                  <strong>
                    <Link to={fichaDoAnimal(true, d.animal_id)}>
                      {d.animais?.nome || d.animais?.brinco}
                    </Link>
                  </strong>
                ),
              },
              { header: 'Tipo', align: ESQUERDA, accessor: (d) => NOME_DO_ARQUIVO[d.tipo] },
              { header: 'Documento', align: ESQUERDA, accessor: (d) => d.nome },
              {
                header: 'Data',
                align: ESQUERDA,
                accessor: (d) =>
                  d.data_documento ? formatDateBR(d.data_documento) : 'Não informada',
              },
              {
                header: 'Guardado em',
                align: ESQUERDA,
                accessor: (d) => formatDateBR(d.created_at),
              },
            ]}
            actions={(d) => (
              <div className="modern-actions">
                <BotaoDaLinha
                  titulo="Baixar"
                  icone={<Download size={18} />}
                  aoClicar={() => void abrirArquivo(d).catch((e: Error) => toast.error(e.message))}
                />
              </div>
            )}
          />
        )}
        {aba === 'PRAZOS' && (
          <ModernTable
            data={regras.map((r) => ({ ...r, id: r.raca }))}
            loading={isLoading}
            emptyState={vazio('Nenhum prazo informado', 'Informe os prazos da associação da raça.')}
            columns={[
              {
                header: 'Raça',
                align: ESQUERDA,
                accessor: (r) => (
                  <Celula
                    principal={<strong>{r.raca}</strong>}
                    apoio={r.associacao ?? 'você informa'}
                  />
                ),
              },
              { header: 'Comunicação de cobertura', align: ESQUERDA, accessor: textoDaCobertura },
              {
                header: 'Registro do potro',
                align: ESQUERDA,
                accessor: (r) => (
                  <Celula
                    principal={textoDoPotro(r)}
                    apoio={r.perde ? 'fora do prazo não registra' : undefined}
                  />
                ),
              },
              {
                header: 'De onde vem',
                align: ESQUERDA,
                accessor: (r) =>
                  r.da_conta ? 'Informado por você' : (r.fonte ?? 'Sem prazo e sem aviso'),
              },
            ]}
            actions={
              podeEditar
                ? (r) => (
                    <div className="modern-actions">
                      <BotaoDaLinha
                        titulo={r.associacao ? 'Editar prazos' : 'Preencher prazos'}
                        tom="edit"
                        icone={<Pencil size={18} />}
                        aoClicar={() => setPrazos({ regra: r })}
                      />
                    </div>
                  )
                : undefined
            }
          />
        )}
      </div>

      {envio &&
        (pedePapel(envio) ? (
          <PainelDoPapelDaCompra linha={envio} aoFechar={() => setEnvio(null)} />
        ) : (
          <PainelDoEnvio linha={envio} aoFechar={() => setEnvio(null)} />
        ))}
      {prazos && (
        <PainelDosPrazos
          regra={prazos.regra}
          regras={data?.regras ?? []}
          aoFechar={() => setPrazos(null)}
        />
      )}
      {guardando && <PainelDoDocumento animais={animais} aoFechar={() => setGuardando(false)} />}
    </div>
  );
};
