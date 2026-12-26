import { concordar } from '../../../../lib/concordar';
import { cliqueNaLinha } from '../../../../lib/cliqueNaLinha';
import React, { useMemo, useState } from 'react';
import { Dna, Pencil, Plus, Trash2 } from 'lucide-react';
import { useMutation, useQuery } from '@tanstack/react-query';
import toast from 'react-hot-toast';
import { SidePanel } from '../../../../components/Layout/SidePanel';
import { soDaEspecie, palavraDoPapel, femeasPorMacho } from '../../../../constants/especies';
import { useCriacao } from '../../../../hooks/useCriacao';
import { supabase } from '../../../../lib/supabase';
import { useConfirm } from '../../../../contexts/ConfirmContext';
import { useParametrosPecuaria } from '../../../../hooks/useParametrosPecuaria';
import { formatDateBR } from '../../../../utils/date';
import { relacaoTouroVaca, type TouroEstacao } from '../../../../utils/estacaoMonta';
import { numero, type AbaEstacaoProps } from './tipos';

const FORA_DO_REBANHO = '__fora__';

export const EstacaoTouros: React.FC<AbaEstacaoProps> = ({
  estacao,
  fatos,
  podeEscrever,
  aoMudar,
}) => {
  const { especieId } = useCriacao();
  const macho = palavraDoPapel('reprodutor', especieId);
  const Macho = macho.charAt(0).toUpperCase() + macho.slice(1);
  const { confirm } = useConfirm();
  const { relacaoTouroVaca: doTouro } = useParametrosPecuaria();
  const limite = femeasPorMacho(especieId, doTouro);
  const [aberto, setAberto] = useState(false);
  const [form, setForm] = useState({
    id: '',
    animal: '',
    identificacao: '',
    lote: '',
    entrada: '',
    saida: '',
  });

  const relacoes = useMemo(
    () => relacaoTouroVaca(fatos.matrizes, fatos.touros, limite),
    [fatos, limite]
  );

  const { data: opcoes } = useQuery({
    queryKey: ['estacao_touros_opcoes', estacao.fazenda_id, ...(especieId ? [especieId] : [])],
    enabled: aberto,
    queryFn: async () => {
      const [touros, lotes] = await Promise.all([
        soDaEspecie(
          supabase
            .from('animais')
            .select('id, brinco, nome, raca, categoria')
            .eq('fazenda_id', estacao.fazenda_id),
          especieId
        )
          .eq('sexo', 'M')
          .eq('castrado', false)
          .in('status', ['ATIVO', 'QUARENTENA'])
          .or(
            'categoria.ilike.Touro%,categoria.ilike.Reprodutor%,categoria.ilike.Garanhão%,categoria.eq.Jumento,categoria.eq.Carneiro,categoria.eq.Bode,finalidade.ilike.reprod%'
          )
          .is('deleted_at', null)
          .order('brinco')
          .limit(300),
        soDaEspecie(
          supabase.from('lotes').select('id, nome').eq('fazenda_id', estacao.fazenda_id),
          especieId
        )
          .is('deleted_at', null)
          .order('nome'),
      ]);
      if (touros.error || lotes.error) {
        throw touros.error ?? lotes.error;
      }
      return { touros: touros.data ?? [], lotes: lotes.data ?? [] };
    },
  });

  const abrir = (t?: TouroEstacao) => {
    setForm({
      id: t?.id ?? '',
      animal: t ? (t.animal_id ?? FORA_DO_REBANHO) : '',
      identificacao: t && !t.animal_id ? t.identificacao : '',
      lote: t?.lote_id ?? '',
      entrada: t?.data_entrada ?? estacao.data_inicio,
      saida: t?.data_saida ?? '',
    });
    setAberto(true);
  };

  const salvar = useMutation({
    mutationFn: async () => {
      if (!form.animal) {
        throw new Error(`Escolha o ${macho}.`);
      }
      const { error } = await supabase.rpc('estacao_monta_salvar_touro', {
        p_estacao_id: estacao.id,
        p_id: form.id || null,
        p_animal_id: form.animal === FORA_DO_REBANHO ? null : form.animal,
        p_identificacao: form.identificacao.trim() || null,
        p_lote_id: form.lote || null,
        p_data_entrada: form.entrada || null,
        p_data_saida: form.saida || null,
      });
      if (error) {
        throw error;
      }
    },
    onSuccess: () => {
      toast.success(`${Macho} salvo na estação.`);
      setAberto(false);
      aoMudar();
    },
    onError: (e: Error) => toast.error(e.message),
  });

  const excluir = async (t: TouroEstacao) => {
    const ok = await confirm({
      title: `Tirar ${macho} da estação`,
      description: `Apagar ${t.identificacao} da estação? Se ele só saiu do lote, edite e informe a data de retirada.`,
      confirmText: 'Apagar',
      cancelText: 'Voltar',
      variant: 'danger',
    });
    if (!ok) {
      return;
    }
    const { error } = await supabase.rpc('estacao_monta_excluir_touro', { p_id: t.id });
    if (error) {
      toast.error(error.message);
      return;
    }
    aoMudar();
  };

  return (
    <>
      <div className="estacao-barra">
        <p className="estacao-aviso">
          O {macho} único do lote na época da concepção vira o pai da cria no parto.
        </p>
        <div style={{ flex: 1 }} />
        {podeEscrever && (
          <button type="button" className="primary-btn" onClick={() => abrir()}>
            <Plus size={14} /> Incluir {macho}
          </button>
        )}
      </div>

      {relacoes.length > 0 && (
        <div className="estacao-cartoes">
          {relacoes.map((r) => (
            <div key={r.lote} className="estacao-cartao">
              <div className="rotulo">{r.lote}</div>
              <div className="valor" style={r.acima ? { color: '#b45309' } : undefined}>
                1 : {numero(r.femeasPorTouro, 0)}
              </div>
              <div className="conta">
                {concordar(
                  `${r.touros} ${macho}(s) para ${r.femeas} fêmea(s)${r.acima ? ` · acima de 1:${limite}` : ''}`
                )}
              </div>
            </div>
          ))}
        </div>
      )}

      {fatos.touros.length === 0 ? (
        <p className="estacao-aviso">Nenhum {macho} na estação.</p>
      ) : (
        <div className="estacao-rolagem">
          <table className="tabela-quadro estacao-tabela" {...cliqueNaLinha}>
            <thead>
              <tr>
                <th>{Macho}</th>
                <th>Lote</th>
                <th>Entrou em</th>
                <th>Retirado em</th>
                {podeEscrever && <th aria-label="Ações" />}
              </tr>
            </thead>
            <tbody>
              {fatos.touros.map((t) => (
                <tr key={t.id}>
                  <td>
                    <strong>{t.identificacao}</strong>{' '}
                    {!t.animal_id && <span className="fraco">fora do rebanho</span>}
                  </td>
                  <td>{t.lote ?? 'Todas as matrizes'}</td>
                  <td>{formatDateBR(t.data_entrada)}</td>
                  <td>{t.data_saida ? formatDateBR(t.data_saida) : 'Fim da estação'}</td>
                  {podeEscrever && (
                    <td className="num" style={{ whiteSpace: 'nowrap' }}>
                      <button
                        type="button"
                        className="action-dot edit"
                        title={`Editar ${macho}`}
                        aria-label={`Editar ${t.identificacao}`}
                        onClick={() => abrir(t)}
                      >
                        <Pencil size={16} />
                      </button>
                      <button
                        type="button"
                        className="action-dot delete"
                        title={`Apagar ${macho}`}
                        aria-label={`Apagar ${t.identificacao}`}
                        onClick={() => excluir(t)}
                      >
                        <Trash2 size={16} />
                      </button>
                    </td>
                  )}
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      )}

      <SidePanel
        isOpen={aberto}
        onClose={() => setAberto(false)}
        onSubmit={(e) => {
          e.preventDefault();
          salvar.mutate();
        }}
        title={form.id ? `Editar ${macho} da estação` : `Incluir ${macho} na estação`}
        subtitle={estacao.nome}
        icon={Dna}
        submitLabel="Salvar"
        loading={salvar.isPending}
      >
        <div className="estacao-formulario">
          <div className="tauze-field-group">
            <label className="tauze-label" htmlFor="estacao-touro">
              {Macho}
            </label>
            <select
              id="estacao-touro"
              className="tauze-input"
              value={form.animal}
              onChange={(e) => setForm({ ...form, animal: e.target.value })}
            >
              <option value="">Escolha o {macho}</option>
              {(opcoes?.touros ?? []).map((t) => (
                <option key={t.id} value={t.id}>
                  {[t.brinco, t.nome, t.raca].filter(Boolean).join(' · ')}
                </option>
              ))}
              <option value={FORA_DO_REBANHO}>{Macho} que não está no rebanho</option>
            </select>
          </div>
          {form.animal === FORA_DO_REBANHO && (
            <div className="tauze-field-group">
              <label className="tauze-label" htmlFor="estacao-touro-nome">
                Identificação do {macho}
              </label>
              <input
                id="estacao-touro-nome"
                className="tauze-input"
                maxLength={80}
                placeholder="Nome, brinco ou registro"
                value={form.identificacao}
                onChange={(e) => setForm({ ...form, identificacao: e.target.value })}
              />
            </div>
          )}
          <div className="tauze-field-group">
            <label className="tauze-label" htmlFor="estacao-touro-lote">
              Lote em que ele fica
            </label>
            <select
              id="estacao-touro-lote"
              className="tauze-input"
              value={form.lote}
              onChange={(e) => setForm({ ...form, lote: e.target.value })}
            >
              <option value="">Com todas as matrizes da estação</option>
              {(opcoes?.lotes ?? []).map((l) => (
                <option key={l.id} value={l.id}>
                  {l.nome}
                </option>
              ))}
            </select>
          </div>
          <div className="linha">
            <div className="tauze-field-group">
              <label className="tauze-label" htmlFor="estacao-touro-entrada">
                Entrada
              </label>
              <input
                id="estacao-touro-entrada"
                type="date"
                className="tauze-input"
                min={estacao.data_inicio}
                max={estacao.data_fim}
                value={form.entrada}
                onChange={(e) => setForm({ ...form, entrada: e.target.value })}
              />
            </div>
            <div className="tauze-field-group">
              <label className="tauze-label" htmlFor="estacao-touro-saida">
                Retirada (se já saiu)
              </label>
              <input
                id="estacao-touro-saida"
                type="date"
                className="tauze-input"
                min={form.entrada || undefined}
                value={form.saida}
                onChange={(e) => setForm({ ...form, saida: e.target.value })}
              />
            </div>
          </div>
        </div>
      </SidePanel>
    </>
  );
};
