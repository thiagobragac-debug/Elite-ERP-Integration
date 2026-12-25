import React, { useMemo, useState } from 'react';
import { Download, LogOut, Plus } from 'lucide-react';
import { useMutation, useQuery } from '@tanstack/react-query';
import toast from 'react-hot-toast';
import { SidePanel } from '../../../../components/Layout/SidePanel';
import {
  AsyncSearchableSelect,
  type Option,
} from '../../../../components/Forms/AsyncSearchableSelect';
import { soDaEspecie, soQuemReproduz, palavraDoPapel } from '../../../../constants/especies';
import { useCriacao } from '../../../../hooks/useCriacao';
import { supabase } from '../../../../lib/supabase';
import { exportToExcel } from '../../../../utils/export';
import { formatDateBR, getTodayStr } from '../../../../utils/date';
import {
  ROTULO_SITUACAO,
  ordemDeParto,
  situacaoNaEstacao,
  type FatoMatriz,
  type SituacaoMatriz,
} from '../../../../utils/estacaoMonta';
import type { AbaEstacaoProps } from './tipos';

const MOTIVOS = ['Venda', 'Morte', 'Descarte', 'Doença', 'Troca de lote', 'Outro'];
const POR_PAGINA = 100;
const PILULA: Record<SituacaoMatriz, string> = {
  PARIDA: 'success',
  PRENHA: 'success',
  VAZIA: 'warning',
  FALHADA: 'warning',
  ABORTOU: 'warning',
  SEM_TOQUE: 'info',
  FORA: 'stopped',
};

const origemDaPrenhez = (f: FatoMatriz, especieId?: string | null) => {
  if (!f.toque_prenha_data && !f.parto_data) {
    return '';
  }
  if (f.prenhez_tipo === 'IATF') {
    return `IATF${f.prenhez_touro ? ` · ${f.prenhez_touro}` : ''}`;
  }
  const macho = palavraDoPapel('reprodutor', especieId).replace(/^./, (l) => l.toUpperCase());
  return f.prenhez_touro ? `${macho} ${f.prenhez_touro}` : `${macho} (monta não vista)`;
};

interface Recusa {
  brinco: string;
  motivo: string;
}

export const EstacaoMatrizes: React.FC<AbaEstacaoProps> = ({
  estacao,
  fatos,
  podeEscrever,
  aoMudar,
}) => {
  const { especieId } = useCriacao();
  const hoje = getTodayStr();
  const entradaPadrao =
    hoje < estacao.data_inicio
      ? estacao.data_inicio
      : hoje > estacao.data_fim
        ? estacao.data_inicio
        : hoje;

  const [busca, setBusca] = useState('');
  const [filtro, setFiltro] = useState<SituacaoMatriz | 'TODAS'>('TODAS');
  const [limite, setLimite] = useState(POR_PAGINA);

  const [incluindo, setIncluindo] = useState(false);
  const [modo, setModo] = useState<'lote' | 'matriz'>('lote');
  const [loteId, setLoteId] = useState('');
  const [animalId, setAnimalId] = useState('');
  const [entrada, setEntrada] = useState(entradaPadrao);
  const [recusadas, setRecusadas] = useState<Recusa[]>([]);

  const [saindo, setSaindo] = useState<FatoMatriz | null>(null);
  const [motivo, setMotivo] = useState('');
  const [dataSaida, setDataSaida] = useState(hoje);

  const linhas = useMemo(
    () => fatos.matrizes.map((f) => ({ f, situacao: situacaoNaEstacao(f, estacao, hoje) })),
    [fatos.matrizes, estacao, hoje]
  );
  const visiveis = useMemo(() => {
    const t = busca.trim().toLowerCase();
    return linhas.filter(
      (l) =>
        (filtro === 'TODAS' || l.situacao === filtro) &&
        (!t || l.f.brinco.toLowerCase().includes(t))
    );
  }, [linhas, filtro, busca]);
  const falhadas = linhas.filter((l) => l.situacao === 'FALHADA');

  const { data: lotes = [] } = useQuery<{ id: string; nome: string }[]>({
    queryKey: ['estacao_lotes_femeas', estacao.fazenda_id, ...(especieId ? [especieId] : [])],
    enabled: incluindo,
    queryFn: async () => {
      const { data, error } = await soDaEspecie(
        supabase
          .from('lotes')
          .select('id, nome, sexo_permitido, status')
          .eq('fazenda_id', estacao.fazenda_id)
          .is('deleted_at', null),
        especieId
      ).order('nome');
      if (error) {
        throw error;
      }
      return (data ?? []).filter(
        (l: { status?: string | null; sexo_permitido?: string | null }) =>
          (l.status === 'ATIVO' || !l.status) && l.sexo_permitido !== 'MACHO'
      );
    },
  });

  const buscarMatriz = async (texto: string): Promise<Option[]> => {
    let q = soDaEspecie(
      supabase
        .from('animais')
        .select('id, brinco, categoria')
        .eq('fazenda_id', estacao.fazenda_id)
        .eq('sexo', 'F')
        .in('status', ['ATIVO', 'QUARENTENA'])
        .is('deleted_at', null),
      especieId
    )
      .order('brinco')
      .limit(30);
    q = soQuemReproduz(q, especieId);
    if (texto.trim()) {
      q = q.ilike('brinco', `%${texto.trim().replace(/[%,()]/g, '')}%`);
    }
    const { data } = await q;
    return (data ?? []).map((a) => ({
      value: a.id,
      label: `${a.brinco}${a.categoria ? ` · ${a.categoria}` : ''}`,
    }));
  };

  const abrirInclusao = () => {
    setLoteId('');
    setAnimalId('');
    setRecusadas([]);
    setEntrada(entradaPadrao);
    setIncluindo(true);
  };

  const incluir = useMutation({
    mutationFn: async () => {
      if (modo === 'lote' ? !loteId : !animalId) {
        throw new Error(modo === 'lote' ? 'Escolha o lote.' : 'Escolha a matriz.');
      }
      const { data, error } = await supabase.rpc('estacao_monta_incluir_matrizes', {
        p_estacao_id: estacao.id,
        p_lote_id: modo === 'lote' ? loteId : null,
        p_animais: modo === 'matriz' ? [animalId] : null,
        p_data: entrada,
      });
      if (error) {
        throw error;
      }
      return data as { incluidas: number; ja_estavam: number; recusadas: Recusa[] };
    },
    onSuccess: (r) => {
      aoMudar();
      setRecusadas(r.recusadas);
      if (r.incluidas > 0) {
        toast.success(
          r.incluidas === 1 ? '1 matriz incluída na estação.' : `${r.incluidas} matrizes incluídas.`
        );
      } else if (r.recusadas.length === 0) {
        toast('Todas já estavam na estação.');
      }
      if (r.recusadas.length === 0) {
        setIncluindo(false);
      }
    },
    onError: (e: Error) => toast.error(e.message),
  });

  const retirar = useMutation({
    mutationFn: async (porEngano: boolean) => {
      const { error } = await supabase.rpc('estacao_monta_retirar_matriz', {
        p_id: saindo!.id,
        p_data: dataSaida,
        p_motivo: motivo || null,
        p_inclusao_errada: porEngano,
      });
      if (error) {
        throw error;
      }
    },
    onSuccess: () => {
      toast.success('Matriz retirada da estação.');
      setSaindo(null);
      aoMudar();
    },
    onError: (e: Error) => toast.error(e.message),
  });

  const exportarFalhadas = () =>
    exportToExcel(
      falhadas.map(({ f }) => ({
        Brinco: f.brinco,
        Lote: f.lote ?? '',
        Ordem: ordemDeParto(f),
        'Entrou em': formatDateBR(f.data_entrada),
        Inseminações: f.inseminacoes.length,
        'Último toque': f.toque ? `${f.toque} em ${formatDateBR(f.toque_data)}` : 'Sem toque',
        Observação: f.toque_prenha_data ? 'Perdeu a prenhez' : '',
      })),
      `falhadas_${estacao.nome.replace(/[^\p{L}\p{N}]+/gu, '_')}`
    );

  return (
    <>
      <div className="tauze-controls-row">
        <input
          className="tauze-input"
          placeholder="Buscar brinco"
          aria-label="Buscar matriz da estação pelo brinco"
          value={busca}
          onChange={(e) => setBusca(e.target.value)}
        />
        <select
          className="tauze-input"
          aria-label="Filtrar por situação"
          value={filtro}
          onChange={(e) => setFiltro(e.target.value as SituacaoMatriz | 'TODAS')}
        >
          <option value="TODAS">Todas as situações ({linhas.length})</option>
          {(Object.keys(ROTULO_SITUACAO) as SituacaoMatriz[]).map((s) => {
            const n = linhas.filter((l) => l.situacao === s).length;
            return n > 0 ? (
              <option key={s} value={s}>
                {ROTULO_SITUACAO[s]} ({n})
              </option>
            ) : null;
          })}
        </select>
        <div className="barra-folga" />
        {falhadas.length > 0 && (
          <button type="button" className="secondary-btn" onClick={exportarFalhadas}>
            <Download size={14} /> Falhadas para descarte ({falhadas.length})
          </button>
        )}
        {podeEscrever && (
          <button type="button" className="primary-btn" onClick={abrirInclusao}>
            <Plus size={14} /> Incluir matrizes
          </button>
        )}
      </div>

      {linhas.length === 0 ? (
        <p className="estacao-aviso">
          Nenhuma matriz na estação. Inclua os lotes postos com{' '}
          {palavraDoPapel('reprodutor', especieId)}; quem recebe IATF ou monta dentro do período
          entra sozinha.
        </p>
      ) : (
        <div className="estacao-rolagem">
          <table className="tabela-quadro estacao-tabela">
            <thead>
              <tr>
                <th>Matriz</th>
                <th>Lote</th>
                <th>Entrou em</th>
                <th className="num">IATFs</th>
                <th>Último toque</th>
                <th>Prenhez de</th>
                <th>Situação</th>
                {podeEscrever && <th aria-label="Ações" />}
              </tr>
            </thead>
            <tbody>
              {visiveis.slice(0, limite).map(({ f, situacao }) => (
                <tr key={f.id}>
                  <td>
                    <strong>{f.brinco}</strong> <span className="fraco">{ordemDeParto(f)}</span>
                  </td>
                  <td>{f.lote ?? '—'}</td>
                  <td>
                    {formatDateBR(f.data_entrada)}
                    {f.data_saida && (
                      <div className="fraco">
                        saiu em {formatDateBR(f.data_saida)} ({f.motivo_saida?.toLowerCase()})
                      </div>
                    )}
                  </td>
                  <td className="num">{f.inseminacoes.length || '—'}</td>
                  <td>{f.toque ? `${f.toque} · ${formatDateBR(f.toque_data)}` : '—'}</td>
                  <td>{origemDaPrenhez(f, especieId) || '—'}</td>
                  <td>
                    <span className={`status-pill ${PILULA[situacao]}`}>
                      {ROTULO_SITUACAO[situacao]}
                    </span>
                  </td>
                  {podeEscrever && (
                    <td className="num">
                      {!f.data_saida && (
                        <button
                          type="button"
                          className="action-dot"
                          title={`Retirar ${f.brinco} da estação`}
                          aria-label={`Retirar ${f.brinco} da estação`}
                          onClick={() => {
                            setMotivo('');
                            setDataSaida(hoje);
                            setSaindo(f);
                          }}
                        >
                          <LogOut size={16} />
                        </button>
                      )}
                    </td>
                  )}
                </tr>
              ))}
            </tbody>
          </table>
          {visiveis.length === 0 && (
            <p className="estacao-aviso" style={{ padding: 12 }}>
              Nenhuma matriz com esse filtro.
            </p>
          )}
        </div>
      )}
      {visiveis.length > limite && (
        <button
          type="button"
          className="secondary-btn"
          style={{ alignSelf: 'center' }}
          onClick={() => setLimite((l) => l + POR_PAGINA)}
        >
          Mostrar mais ({visiveis.length - limite})
        </button>
      )}

      <SidePanel
        isOpen={incluindo}
        onClose={() => setIncluindo(false)}
        onSubmit={(e) => {
          e.preventDefault();
          incluir.mutate();
        }}
        title="Incluir matrizes na estação"
        subtitle={estacao.nome}
        icon={Plus}
        submitLabel="Incluir"
        loading={incluir.isPending}
      >
        <div className="estacao-formulario">
          <div className="tauze-tab-group" style={{ alignSelf: 'flex-start' }}>
            <button
              type="button"
              className={`tauze-tab-item ${modo === 'lote' ? 'active' : ''}`}
              onClick={() => setModo('lote')}
            >
              Lote inteiro
            </button>
            <button
              type="button"
              className={`tauze-tab-item ${modo === 'matriz' ? 'active' : ''}`}
              onClick={() => setModo('matriz')}
            >
              Uma matriz
            </button>
          </div>
          {modo === 'lote' ? (
            <div className="tauze-field-group">
              <label className="tauze-label" htmlFor="estacao-lote">
                Lote
              </label>
              <select
                id="estacao-lote"
                className="tauze-input"
                value={loteId}
                onChange={(e) => setLoteId(e.target.value)}
              >
                <option value="">Escolha o lote</option>
                {lotes.map((l) => (
                  <option key={l.id} value={l.id}>
                    {l.nome}
                  </option>
                ))}
              </select>
            </div>
          ) : (
            <div className="tauze-field-group">
              <label className="tauze-label">Matriz</label>
              <AsyncSearchableSelect
                value={animalId}
                onChange={setAnimalId}
                loadOptions={buscarMatriz}
                defaultOptions
                placeholder="Buscar pelo brinco"
              />
            </div>
          )}
          <div className="tauze-field-group">
            <label className="tauze-label" htmlFor="estacao-entrada">
              Entrada na estação
            </label>
            <input
              id="estacao-entrada"
              type="date"
              className="tauze-input"
              min={estacao.data_inicio}
              max={estacao.data_fim}
              value={entrada}
              onChange={(e) => setEntrada(e.target.value)}
            />
          </div>
          <p className="estacao-aviso">
            Prenhas e {palavraDoPapel('jovem_femea', especieId, true)} abaixo da idade ou do peso
            mínimo ficam de fora. Matriz parida com cria ao pé entra normalmente.
          </p>
          {recusadas.length > 0 && (
            <div>
              <h4 className="estacao-titulo">Não entraram ({recusadas.length})</h4>
              <div className="estacao-rolagem" style={{ maxHeight: 260, marginTop: 8 }}>
                <table className="tabela-quadro estacao-tabela">
                  <tbody>
                    {recusadas.map((r) => (
                      <tr key={r.brinco}>
                        <td>
                          <strong>{r.brinco}</strong>
                        </td>
                        <td>{r.motivo}</td>
                      </tr>
                    ))}
                  </tbody>
                </table>
              </div>
            </div>
          )}
        </div>
      </SidePanel>

      <SidePanel
        isOpen={!!saindo}
        onClose={() => setSaindo(null)}
        onSubmit={(e) => {
          e.preventDefault();
          if (!motivo) {
            toast.error('Informe o motivo da saída.');
            return;
          }
          retirar.mutate(false);
        }}
        title={`Retirar ${saindo?.brinco ?? ''} da estação`}
        subtitle={estacao.nome}
        icon={LogOut}
        submitLabel="Retirar"
        loading={retirar.isPending}
      >
        <div className="estacao-formulario">
          <div className="linha">
            <div className="tauze-field-group">
              <label className="tauze-label" htmlFor="estacao-motivo">
                Motivo
              </label>
              <select
                id="estacao-motivo"
                className="tauze-input"
                value={motivo}
                onChange={(e) => setMotivo(e.target.value)}
              >
                <option value="">Escolha</option>
                {MOTIVOS.map((m) => (
                  <option key={m} value={m}>
                    {m}
                  </option>
                ))}
              </select>
            </div>
            <div className="tauze-field-group">
              <label className="tauze-label" htmlFor="estacao-saida">
                Data da saída
              </label>
              <input
                id="estacao-saida"
                type="date"
                className="tauze-input"
                min={saindo?.data_entrada}
                max={hoje}
                value={dataSaida}
                onChange={(e) => setDataSaida(e.target.value)}
              />
            </div>
          </div>
          <p className="estacao-aviso">
            Ela continua na conta da taxa de prenhez. Só venda ou morte antes de 21 dias de
            exposição tira a matriz do cálculo.
          </p>
          <button
            type="button"
            className="secondary-btn"
            style={{ alignSelf: 'flex-start' }}
            disabled={retirar.isPending}
            onClick={() => retirar.mutate(true)}
          >
            Foi incluída por engano: apagar da estação
          </button>
        </div>
      </SidePanel>
    </>
  );
};
