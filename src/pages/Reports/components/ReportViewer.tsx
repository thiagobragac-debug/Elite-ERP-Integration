import React from 'react';
import { createPortal } from 'react-dom';
import { Download, FileText, Printer, Search, Share2, X } from 'lucide-react';
import toast from 'react-hot-toast';
import { ModernTable } from '../../../components/DataTable/ModernTable';
import { EmptyState } from '../../../components/Feedback/EmptyState';
import { useTenant } from '../../../contexts/TenantContext';
import { nomeDaEspecie } from '../../../constants/telasPorEspecie';
import { LEEM_TUDO, SEGUEM_CRIACAO } from '../../../hooks/report-handlers';
import { useCriacao } from '../../../hooks/useCriacao';
import { useDebounce } from '../../../hooks/useDebounce';
import {
  avisoExportacaoCortada,
  fetchReportForExport,
  LIMITE_EXPORTACAO,
  useReportData,
} from '../../../hooks/useReportData';
import { descreverFazenda } from '../../../lib/descreverFazenda';
import type { ColunaRelatorio } from '../../../types/reports';
import { hojeBrasilia } from '../../../utils/date';
import { emitenteAtual, exportToBrazilianCSV } from '../../../utils/export';
import {
  baixarArquivo,
  compartilharPdf,
  imprimirPdf,
  montarRelatorioPdf,
} from '../../../utils/relatorioPdf';
import {
  RELATORIOS_COM_PERIODO,
  RELATORIOS_PERIODO_OBRIGATORIO,
  RELATORIOS_POR_DATA,
  type RelatorioCatalogo,
} from '../catalogo';
import { periodoEfetivo, resolverPeriodo } from '../periodo';
import { registrarGeracao } from '../registrarGeracao';
import {
  FiltrosDoRelatorio,
  useOpcoesDeFiltro,
  type ValoresDosFiltros,
} from './FiltrosDoRelatorio';
import './ReportViewer.css';

interface ReportViewerProps {
  report: RelatorioCatalogo;
  /** id do período escolhido na tela (ver periodo.ts); sem ele, posição de hoje */
  periodo?: string;
  onClose: () => void;
}

const LINHAS_POR_PAGINA = 15;
const SEM_FILTROS: NonNullable<RelatorioCatalogo['filtros']> = [];

export const ReportViewer: React.FC<ReportViewerProps> = ({
  report,
  periodo: periodoInicial = 'todos',
  onClose,
}) => {
  const { activeFarmId, activeTenantId, userProfile, refreshProfile } = useTenant();
  const { especies, escolhida } = useCriacao();
  const escolheCriacao = especies.length > 1 && SEGUEM_CRIACAO.has(report.id);
  const filtros = React.useMemo(() => {
    const doRelatorio = report.filtros ?? SEM_FILTROS;
    return escolheCriacao
      ? [
          {
            id: 'especieId',
            tipo: 'opcao' as const,
            rotulo: 'Criação',
            vazio: 'Todas',
            opcoes: especies.map((id) => ({ valor: id, rotulo: nomeDaEspecie(id) })),
          },
          ...doRelatorio,
        ]
      : doRelatorio;
  }, [report.filtros, escolheCriacao, especies]);
  const comPeriodo = RELATORIOS_COM_PERIODO.has(report.id);
  const exigePeriodo = RELATORIOS_PERIODO_OBRIGATORIO.has(report.id);
  const porData = RELATORIOS_POR_DATA.has(report.id);
  const leTudo = LEEM_TUDO.has(report.id);

  const [periodoEscolhido, setPeriodoEscolhido] = React.useState(periodoInicial);
  const [valores, setValores] = React.useState<ValoresDosFiltros>(
    (): ValoresDosFiltros => (escolheCriacao ? { especieId: escolhida } : {})
  );
  const mudarValores = (novos: ValoresDosFiltros) =>
    // o lote escolhido é da criação anterior
    setValores(novos.especieId === valores.especieId ? novos : { ...novos, lote: '' });
  const [pagina, setPagina] = React.useState(1);
  const [ocupado, setOcupado] = React.useState(false);
  const aplicados = useDebounce(valores, 400);
  const { opcoes, falhou: opcoesFalharam } = useOpcoesDeFiltro(
    filtros,
    activeTenantId,
    activeFarmId,
    valores.especieId
  );

  const periodoId = periodoEfetivo(periodoEscolhido, exigePeriodo);
  const periodo = React.useMemo(
    () => (comPeriodo ? resolverPeriodo(periodoId) : null),
    [comPeriodo, periodoId]
  );
  const filters = React.useMemo(() => {
    const f: Record<string, string> = {};
    for (const [k, v] of Object.entries(aplicados)) {
      if (v.trim()) {
        f[k] = v.trim();
      }
    }
    if (escolheCriacao) {
      f.especieId = aplicados.especieId ?? '';
    }
    if (periodo?.dateStart && periodo.dateEnd) {
      f.dateStart = periodo.dateStart;
      f.dateEnd = periodo.dateEnd;
    }
    return f;
  }, [aplicados, periodo, escolheCriacao]);

  const { data, stats, columns, totalCount, meta, loading, error, refresh } = useReportData(
    report.id,
    leTudo
      ? { page: 1, pageSize: LIMITE_EXPORTACAO, filters, barras: false }
      : { page: pagina, pageSize: LINHAS_POR_PAGINA, filters, barras: false }
  );
  const colunas = columns as unknown as ColunaRelatorio[];

  // filtro novo volta à primeira página
  const chave = JSON.stringify(filters);
  const [chaveAnterior, setChaveAnterior] = React.useState(chave);
  if (chaveAnterior !== chave) {
    setChaveAnterior(chave);
    setPagina(1);
  }

  const textoDoPeriodo = (m: Record<string, any> = {}): string =>
    m.periodo ??
    (comPeriodo
      ? periodo?.dateStart
        ? periodo.rotulo
        : 'Sem filtro de período'
      : 'Posição de hoje');
  const filtrosEmTexto = filtros
    .filter((f) => filters[f.id])
    .map((f) => {
      const v = filters[f.id];
      const rotulo = opcoes[f.id]?.find((o) => o.valor === v)?.rotulo ?? v;
      return f.tipo === 'busca' ? `busca por "${v}"` : `${f.rotulo}: ${rotulo}`;
    });
  // o resumo acompanha a criação; os outros filtros, só a lista
  const temFiltro = Object.keys(filters).some((k) => k !== 'especieId');
  const mostraResumo = !(report.resumoSemFiltro && temFiltro);

  React.useEffect(() => {
    const tecla = (e: KeyboardEvent) => e.key === 'Escape' && onClose();
    window.addEventListener('keydown', tecla);
    return () => window.removeEventListener('keydown', tecla);
  }, [onClose]);

  /** Relê o relatório inteiro com os filtros da tela; null = já avisou o motivo. */
  const carregarTudo = async () => {
    const r = await fetchReportForExport(
      report.id,
      activeTenantId || '',
      activeFarmId || undefined,
      filters
    );
    if (r.error) {
      toast.error(`O arquivo não foi gerado: ${r.error}`);
      return null;
    }
    if (r.data.length === 0) {
      toast.error('Não há registros com estes filtros.');
      return null;
    }
    if (r.truncado) {
      toast(avisoExportacaoCortada, { duration: 8000 });
    }
    return r;
  };

  const nomeDoArquivo = `${report.title.replace(/[^\p{L}\p{N}]+/gu, '_').replace(/_$/, '')}_${hojeBrasilia()}`;

  const nomeDaFazenda = async () =>
    report.daEmpresa
      ? 'Empresa inteira (não separa por fazenda)'
      : await descreverFazenda(activeTenantId || '', activeFarmId);
  const avisosDe = (r: { truncado?: boolean; meta?: Record<string, any> }): string[] => [
    ...(r.truncado ? [avisoExportacaoCortada] : []),
    ...(r.meta?.avisos ?? []),
  ];

  const gerarPdf = async () => {
    const r = await carregarTudo();
    if (!r) {
      return null;
    }
    return montarRelatorioPdf({
      titulo: report.title,
      empresa: emitenteAtual(),
      fazenda: await nomeDaFazenda(),
      periodo: textoDoPeriodo(r.meta),
      filtros: filtrosEmTexto,
      resumo: mostraResumo ? r.stats.map((s) => ({ rotulo: s.label, valor: String(s.value) })) : [],
      colunas: r.columns,
      linhas: r.data,
      avisos: avisosDe(r),
      incompleto: r.truncado,
      usuario: userProfile?.full_name || userProfile?.email,
      emitidoEm: new Date(),
    });
  };

  const executar = (acao: () => Promise<boolean>) => async () => {
    setOcupado(true);
    try {
      if (await acao()) {
        void registrarGeracao(userProfile?.id, report.id, refreshProfile);
      }
    } catch (e) {
      console.error('[relatorio] arquivo', e);
      toast.error('Não foi possível gerar o arquivo. Tente de novo.');
    } finally {
      setOcupado(false);
    }
  };

  const baixarPdf = executar(async () => {
    const pdf = await gerarPdf();
    if (pdf) {
      baixarArquivo(pdf, `${nomeDoArquivo}.pdf`);
    }
    return !!pdf;
  });
  const imprimir = executar(async () => {
    const pdf = await gerarPdf();
    if (pdf && !(await imprimirPdf(pdf))) {
      baixarArquivo(pdf, `${nomeDoArquivo}.pdf`);
      toast.success('O PDF foi baixado: imprima a partir dele.');
    }
    return !!pdf;
  });
  const compartilhar = executar(async () => {
    const pdf = await gerarPdf();
    if (!pdf) {
      return false;
    }
    const como = await compartilharPdf(pdf, `${nomeDoArquivo}.pdf`, report.title);
    if (como === 'baixado') {
      toast.success('O PDF foi baixado: anexe na mensagem ou no e-mail.');
    }
    return como !== 'cancelado';
  });
  const baixarPlanilha = executar(async () => {
    const r = await carregarTudo();
    if (r) {
      const empresa = emitenteAtual();
      exportToBrazilianCSV(r.data, r.columns, report.title, [
        ['Relatório', report.title],
        ['Empresa', [empresa?.nome, empresa?.documento].filter(Boolean).join(' · ')],
        ['Fazenda', await nomeDaFazenda()],
        ['Período', textoDoPeriodo(r.meta)],
        ...(filtrosEmTexto.length ? [['Filtros', filtrosEmTexto.join('; ')]] : []),
        ...avisosDe(r).map((a) => ['Atenção', a]),
      ]);
    }
    return !!r;
  });

  const acoes = [
    { rotulo: 'PDF', titulo: 'Baixar em PDF', icone: FileText, acao: baixarPdf },
    { rotulo: 'Planilha', titulo: 'Baixar planilha (CSV)', icone: Download, acao: baixarPlanilha },
    { rotulo: 'Imprimir', titulo: 'Imprimir', icone: Printer, acao: imprimir },
    { rotulo: 'Compartilhar', titulo: 'Compartilhar o PDF', icone: Share2, acao: compartilhar },
  ];
  const Icone = report.icon;

  return createPortal(
    <div className="report-viewer-overlay" onClick={onClose}>
      <div
        className="viewer-container"
        role="dialog"
        aria-modal="true"
        aria-label={report.title}
        onClick={(e) => e.stopPropagation()}
      >
        <header className="viewer-header">
          <div>
            <h2>
              <Icone size={20} style={{ color: report.color, verticalAlign: '-3px' }} />{' '}
              {report.title}
            </h2>
            <p>{report.desc}</p>
            <p className="viewer-periodo">{textoDoPeriodo(meta)}</p>
          </div>
          <div className="viewer-actions">
            {acoes.map(({ rotulo, titulo, icone: IconeAcao, acao }) => (
              <button
                key={rotulo}
                type="button"
                title={titulo}
                aria-label={titulo}
                onClick={acao}
                disabled={ocupado || loading || !!error}
              >
                <IconeAcao size={18} />
                <span>{rotulo}</span>
              </button>
            ))}
            <button type="button" title="Fechar" aria-label="Fechar" onClick={onClose}>
              <X size={20} />
            </button>
          </div>
        </header>

        <div className="viewer-content">
          <FiltrosDoRelatorio
            filtros={filtros}
            opcoes={opcoes}
            valores={valores}
            onChange={mudarValores}
            tipoPeriodo={porData ? 'data' : comPeriodo ? 'intervalo' : 'nenhum'}
            exigePeriodo={exigePeriodo}
            periodo={periodoId}
            periodoPadrao={!!meta.periodo}
            onPeriodo={setPeriodoEscolhido}
          />
          {opcoesFalharam && (
            <p className="relatorio-avisos">Não foi possível carregar as opções de filtro.</p>
          )}
          {error ? (
            <div className="report-error" role="alert">
              <strong>Não foi possível carregar este relatório.</strong>
              <span>{error}</span>
              <button className="primary-btn" type="button" onClick={() => refresh()}>
                Tentar de novo
              </button>
            </div>
          ) : (
            <>
              {mostraResumo && stats.length > 0 && (
                <dl className="relatorio-resumo">
                  {stats.map((s, i) => (
                    <div key={i}>
                      <dt>{s.label as string}</dt>
                      <dd>{s.value as string | number}</dd>
                      <p>{(s.change as string) || (s.subtitle as string)}</p>
                    </div>
                  ))}
                </dl>
              )}
              {Array.isArray(meta.avisos) && meta.avisos.length > 0 && (
                <ul className="relatorio-avisos">
                  {(meta.avisos as string[]).map((a) => (
                    <li key={a}>{a}</li>
                  ))}
                </ul>
              )}
              <ModernTable
                key={leTudo ? chave : 'servidor'}
                emptyState={
                  <EmptyState
                    title="Nenhum registro"
                    description={
                      temFiltro
                        ? 'Nada foi encontrado com este período e estes filtros.'
                        : 'Ainda não há lançamentos para este relatório.'
                    }
                    icon={Search}
                  />
                }
                data={data as unknown as { id: string | number }[]}
                columns={columns as any}
                loading={loading}
                totalCount={leTudo ? data.length : totalCount}
                currentPage={leTudo ? undefined : pagina}
                onPageChange={leTudo ? undefined : setPagina}
                itemsPerPage={LINHAS_POR_PAGINA}
              />
            </>
          )}
        </div>
      </div>
    </div>,
    document.body
  );
};
