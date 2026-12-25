import React, { useMemo, useState } from 'react';
import { Link } from 'react-router-dom';
import toast from 'react-hot-toast';
import { FileText, FlaskConical, Search, Snowflake, Trash2, Undo2, XCircle } from 'lucide-react';
import { ModernTable } from '../../components/DataTable/ModernTable';
import { BotaoExportar, type FormatoExportacao } from '../../components/DataTable/BotaoExportar';
import { EmptyState } from '../../components/Feedback/EmptyState';
import { FalhaAoCarregar } from '../../components/Feedback/FalhaAoCarregar';
import { useConfirm } from '../../contexts/ConfirmContext';
import { usePermissions } from '../../hooks/usePermissions';
import { fichaDoAnimal } from '../../lib/criacaoDaRota';
import { supabase } from '../../lib/supabase';
import { formatDateBR, getTodayStr } from '../../utils/date';
import {
  diaCurto,
  paraTransferir,
  passoDaEgua,
  seloDoEmbriao,
  type EmbriaoDaEstacao,
} from '../../utils/haras';
import { erroDoHaras } from './erroDoHaras';
import { exportarLista } from './exportarLista';
import { baixarLaudoDaTransferencia } from './laudoDaTransferencia';
import { AbasDaReproducao, Celula, Selo, type AbaDaReproducao } from './PecasDaReproducao';
import type { PainelDaReproducao } from './PaineisDaReproducao';
import { useAcompanhamento, useEmbrioes, useRelerReproducao } from './useReproducaoDoHaras';

type Acao = 'congelar' | 'descartar' | 'voltar' | 'desfazer' | 'excluir_coleta';
/** Uma linha é um embrião ou a doadora que está no dia da coleta. */
type Linha =
  | { tipo: 'embriao'; id: string; embriao: EmbriaoDaEstacao }
  | { tipo: 'coletar'; id: string; doadora: string; garanhao: string | null; ate: string };

const PERGUNTA: Record<Exclude<Acao, 'congelar' | 'voltar'>, (e: EmbriaoDaEstacao) => string[]> = {
  descartar: (e) => [
    `Descartar ${e.codigo}?`,
    'Ele sai da lista de transferência. Dá para voltar atrás depois.',
    'Descartar',
  ],
  desfazer: (e) => [
    'Desfazer a transferência?',
    `${e.codigo} volta para a lista e ${e.receptora_nome} fica livre de novo.`,
    'Desfazer',
  ],
  excluir_coleta: (e) => [
    'Excluir esta coleta?',
    `Coleta de ${e.doadora_nome} em ${formatDateBR(e.coletado_em)}. Todos os embriões dela são excluídos juntos.`,
    'Excluir',
  ],
};

interface Props {
  aoMudarAba: (aba: AbaDaReproducao) => void;
  busca: string;
  aoBuscar: (texto: string) => void;
  podeLancar: boolean;
  aoAbrirPainel: (painel: PainelDaReproducao) => void;
}

export const ListaDeEmbrioes: React.FC<Props> = ({
  aoMudarAba,
  busca,
  aoBuscar,
  podeLancar,
  aoAbrirPainel,
}) => {
  const hoje = getTodayStr();
  const { data, isLoading, isError, refetch } = useEmbrioes();
  const { data: acompanhamento } = useAcompanhamento();
  const { confirm } = useConfirm();
  const { can } = usePermissions();
  const reler = useRelerReproducao();
  const [ocupado, setOcupado] = useState<string | null>(null);
  const podeExcluir = podeLancar && can('bovinocultura_reproducao', 'delete');
  const termo = busca.trim().toLowerCase();

  const embrioes = useMemo(
    () =>
      (data?.embrioes ?? []).filter((e) =>
        [e.codigo, e.doadora_nome, e.garanhao_nome, e.receptora_nome].some((t) =>
          t?.toLowerCase().includes(termo)
        )
      ),
    [data, termo]
  );
  // quem está no dia da coleta aparece aqui sem ninguém ter de procurar no acompanhamento
  const linhas: Linha[] = [
    ...(acompanhamento?.eguas ?? [])
      .filter((e) => passoDaEgua(e, hoje)?.acao === 'coletar' && passoDaEgua(e, hoje)?.paraHoje)
      .filter((e) => [e.nome, e.garanhao_nome].some((t) => t?.toLowerCase().includes(termo)))
      .map((e) => ({
        tipo: 'coletar' as const,
        id: e.id,
        doadora: e.nome,
        garanhao: e.garanhao_nome,
        ate: passoDaEgua(e, hoje)?.texto ?? '',
      })),
    ...embrioes.map((embriao) => ({
      tipo: 'embriao' as const,
      id: embriao.id ?? embriao.coleta_id,
      embriao,
    })),
  ];

  const fazer = async (acao: Acao, e: EmbriaoDaEstacao) => {
    if (acao !== 'congelar' && acao !== 'voltar') {
      const [title, description, confirmText] = PERGUNTA[acao](e);
      const ok = await confirm({
        title,
        description,
        confirmText,
        cancelText: 'Cancelar',
        variant: 'danger',
      });
      if (!ok) {
        return;
      }
    }
    setOcupado(e.id ?? e.coleta_id);
    const { error } = await supabase.rpc('haras_embriao_acao', {
      p_id: acao === 'excluir_coleta' ? e.coleta_id : (e.id as string),
      p_acao: acao,
    });
    setOcupado(null);
    if (error) {
      toast.error(erroDoHaras(error), { duration: 9000 });
      return;
    }
    toast.success(acao === 'excluir_coleta' ? 'Coleta excluída.' : `${e.codigo} atualizado.`);
    reler();
  };

  const exportar = (formato: FormatoExportacao) =>
    exportarLista(
      formato,
      embrioes.map((e) => ({
        Embriao: e.codigo || '',
        Coleta: formatDateBR(e.coletado_em),
        Doadora: e.doadora_nome,
        Garanhao: e.garanhao_nome,
        Congelado_em: e.congelado_em ? formatDateBR(e.congelado_em) : '',
        Transferencia: e.transferido_em ? formatDateBR(e.transferido_em) : '',
        Receptora: e.receptora_nome || '',
        Situacao: seloDoEmbriao(e, hoje).texto,
        Parto_previsto: e.parto_previsto ? formatDateBR(e.parto_previsto) : '',
      })),
      'embrioes_da_estacao',
      'Embriões da estação'
    );

  const icone = (e: EmbriaoDaEstacao, acao: Acao, nome: string, desenho: React.ReactNode) => (
    <button
      type="button"
      className={`action-dot ${acao === 'excluir_coleta' ? 'delete' : ''}`}
      title={nome}
      aria-label={`${nome}: ${e.codigo ?? e.doadora_nome}`}
      disabled={ocupado === (e.id ?? e.coleta_id)}
      onClick={() => void fazer(acao, e)}
    >
      {desenho}
    </button>
  );

  const acoes = (l: Linha) => {
    if (l.tipo === 'coletar') {
      return podeLancar ? (
        <button
          type="button"
          className="glass-btn secondary haras-acao"
          onClick={() => aoAbrirPainel({ tipo: 'coleta', eguaId: l.id })}
        >
          Coletar
        </button>
      ) : null;
    }
    const e = l.embriao;
    const espera = paraTransferir(e);
    return (
      <>
        {podeLancar && espera && (
          <button
            type="button"
            className="glass-btn secondary haras-acao"
            onClick={() => aoAbrirPainel({ tipo: 'transferencia', embriaoId: e.id as string })}
          >
            Transferir
          </button>
        )}
        {e.transferido_em && (
          <button
            type="button"
            className="glass-btn secondary haras-acao"
            onClick={() => void baixarLaudoDaTransferencia(e)}
          >
            <FileText size={16} />
            Laudo
          </button>
        )}
        {podeLancar && (
          <>
            {e.situacao === 'disponivel' &&
              icone(e, 'congelar', 'Congelar', <Snowflake size={18} />)}
            {espera && icone(e, 'descartar', 'Descartar', <XCircle size={18} />)}
            {(e.situacao === 'descartado' || e.situacao === 'congelado') &&
              icone(
                e,
                'voltar',
                e.situacao === 'descartado' ? 'Desfazer o descarte' : 'Desfazer o congelamento',
                <Undo2 size={18} />
              )}
          </>
        )}
        {podeExcluir &&
          e.situacao === 'aguardando' &&
          icone(e, 'desfazer', 'Desfazer a transferência', <Undo2 size={18} />)}
        {podeExcluir &&
          !e.transferido_em &&
          icone(e, 'excluir_coleta', 'Excluir a coleta', <Trash2 size={18} />)}
      </>
    );
  };

  return (
    <>
      <div className="tauze-controls-row">
        <AbasDaReproducao valor="EMBRIOES" aoMudar={aoMudarAba} />
        <div className="tauze-search-wrapper">
          <Search size={18} className="s-icon" />
          <input
            type="text"
            className="tauze-search-input"
            placeholder="Buscar embrião ou égua..."
            value={busca}
            onChange={(e) => aoBuscar(e.target.value)}
          />
        </div>
        <div className="tauze-filter-group">
          <BotaoExportar aoExportar={exportar} desabilitado={embrioes.length === 0} />
        </div>
      </div>
      <div className="management-content">
        <ModernTable
          data={linhas}
          loading={isLoading}
          emptyState={
            isError ? (
              <FalhaAoCarregar oQue="os embriões" aoTentar={refetch} />
            ) : termo ? (
              <EmptyState
                title="Nenhum embrião com essa busca"
                description="Confira o código ou o nome, ou apague a busca para ver todos."
                icon={Search}
              />
            ) : (
              <EmptyState
                title="Nenhum embrião na estação"
                description="Lance a primeira coleta. A doadora aparece aqui sozinha no dia de coletar."
                icon={FlaskConical}
              />
            )
          }
          columns={[
            {
              header: 'Embrião',
              align: 'left' as const,
              accessor: (l) =>
                l.tipo === 'coletar' ? (
                  <Celula principal={<strong>A coletar</strong>} apoio={l.ate.toLowerCase()} />
                ) : (
                  <Celula
                    principal={<strong>{l.embriao.codigo ?? 'Sem embrião'}</strong>}
                    apoio={`coletado em ${diaCurto(l.embriao.coletado_em, hoje)}`}
                  />
                ),
            },
            {
              header: 'Doadora e garanhão',
              align: 'left' as const,
              accessor: (l) => (
                <Celula
                  principal={
                    <Link
                      to={fichaDoAnimal(true, l.tipo === 'coletar' ? l.id : l.embriao.doadora_id)}
                    >
                      {l.tipo === 'coletar' ? l.doadora : l.embriao.doadora_nome}
                    </Link>
                  }
                  apoio={`× ${(l.tipo === 'coletar' ? l.garanhao : l.embriao.garanhao_nome) || 'garanhão não informado'}`}
                />
              ),
            },
            {
              header: 'Receptora',
              align: 'left' as const,
              accessor: (l) => {
                const e = l.tipo === 'embriao' ? l.embriao : null;
                if (e?.receptora_id && e.transferido_em) {
                  return (
                    <Celula
                      principal={
                        <Link to={fichaDoAnimal(true, e.receptora_id)}>{e.receptora_nome}</Link>
                      }
                      apoio={`transferido em ${diaCurto(e.transferido_em, hoje)}`}
                    />
                  );
                }
                return !e || paraTransferir(e) ? 'A escolher' : 'Nenhuma';
              },
            },
            {
              header: 'Situação',
              align: 'left' as const,
              accessor: (l) => (
                <Selo
                  {...(l.tipo === 'coletar'
                    ? { texto: 'Hoje', tom: 'warning' }
                    : seloDoEmbriao(l.embriao, hoje))}
                />
              ),
            },
            {
              header: 'Parto previsto',
              align: 'left' as const,
              accessor: (l) =>
                l.tipo === 'embriao' && l.embriao.parto_previsto
                  ? formatDateBR(l.embriao.parto_previsto)
                  : 'Sem data',
            },
          ]}
          actions={acoes}
        />
      </div>
    </>
  );
};
