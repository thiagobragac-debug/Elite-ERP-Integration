import React, { useState } from 'react';
import { Eye } from 'lucide-react';
import toast from 'react-hot-toast';
import { DateInput } from '../../../components/Form/DateInput';
import { SidePanel } from '../../../components/Layout/SidePanel';
import { palavraDoPapel } from '../../../constants/especies';
import { quantos } from '../../../lib/concordar';
import { supabase } from '../../../lib/supabase';
import { hojeBrasilia } from '../../../utils/date';
import {
  CORES_DA_MUCOSA,
  itensDaAvaliacao,
  NOTA_PARA_TRATAR,
  type Avaliacao,
  type SituacaoVermes,
} from '../../../utils/verminose';

/** O servidor aceita até este tanto por chamada; reenviar o mesmo dia só corrige. */
const POR_ENVIO = 1000;
const NOTAS = [1, 2, 3, 4, 5];

interface Props {
  fazendaId: string;
  especieId: string;
  linhas: SituacaoVermes[];
  lotes: [string, string][];
  loteInicial: string;
  onFechar: () => void;
  /** Animais com nota para tratar, para já saírem marcados. */
  onGravado: (paraTratar: string[]) => void;
}

/** Uma nota por animal, lote por lote, na ordem em que passam no brete. */
export const AvaliarVermesModal: React.FC<Props> = ({
  fazendaId,
  especieId,
  linhas,
  lotes,
  loteInicial,
  onFechar,
  onGravado,
}) => {
  const [lote, setLote] = useState(loteInicial || (lotes.length === 1 ? lotes[0][0] : ''));
  const [data, setData] = useState(hojeBrasilia());
  const [notas, setNotas] = useState<Record<string, Avaliacao>>({});
  const [salvando, setSalvando] = useState(false);

  const doLote = lote ? linhas.filter((l) => (l.lote_id ?? 'SEM_LOTE') === lote) : [];
  const comNota = doLote.filter((l) => notas[l.animal_id]?.nota).length;
  const mudar = (id: string, patch: Avaliacao) =>
    setNotas((p) => ({ ...p, [id]: { ...p[id], ...patch } }));

  const salvar = async () => {
    const { itens, erro } = itensDaAvaliacao(doLote, notas);
    if (erro || !data || data > hojeBrasilia()) {
      toast.error(erro ?? 'Confira a data: ela não pode ficar vazia nem ser futura.');
      return;
    }
    setSalvando(true);
    try {
      for (let i = 0; i < itens.length; i += POR_ENVIO) {
        // eslint-disable-next-line no-await-in-loop -- um bloco depois do outro: o erro diz onde parou
        const { error } = await (supabase.rpc as any)('verminose_registrar', {
          p_fazenda_id: fazendaId,
          p_data: data,
          p_itens: itens.slice(i, i + POR_ENVIO),
        });
        if (error) {
          throw error;
        }
      }
      const tratar = itens.filter((i) => i.nota >= NOTA_PARA_TRATAR).map((i) => i.animal_id);
      toast.success(
        `${quantos(itens.length, 'animal avaliado', 'animais avaliados')}. ${
          tratar.length > 0
            ? `${quantos(tratar.length, 'precisa', 'precisam')} de vermífugo e já ${tratar.length === 1 ? 'está marcado' : 'estão marcados'} na lista.`
            : 'Nenhum precisa de vermífugo.'
        }`,
        { duration: 7000 }
      );
      onGravado(tratar);
      onFechar();
    } catch (e: any) {
      toast.error(e?.message ?? 'Não foi possível gravar a avaliação.', { duration: 9000 });
    } finally {
      setSalvando(false);
    }
  };

  return (
    <SidePanel
      isOpen
      onClose={onFechar}
      onSubmit={(e) => {
        e.preventDefault();
        void salvar();
      }}
      title="Avaliar vermes e anemia"
      subtitle="Compare a cor de dentro da pálpebra com o cartão e dê a nota"
      icon={Eye}
      loading={salvando}
      size="large"
      submitLabel={comNota > 0 ? `Gravar ${quantos(comNota, 'nota', 'notas')}` : 'Gravar notas'}
    >
      <div className="form-grid">
        <div className="tauze-field-group">
          <label className="tauze-label" htmlFor="vermes-lote">
            Lote
          </label>
          <select
            id="vermes-lote"
            className="tauze-input"
            value={lote}
            onChange={(e) => setLote(e.target.value)}
          >
            <option value="">Escolha o lote</option>
            {lotes.map(([id, nome]) => (
              <option key={id} value={id}>
                {nome}
              </option>
            ))}
          </select>
        </div>
        <div className="tauze-field-group">
          <label className="tauze-label" htmlFor="vermes-data">
            Data
          </label>
          <DateInput
            id="vermes-data"
            type="date"
            className="tauze-input"
            value={data}
            max={hojeBrasilia()}
            onChange={(e) => setData(e.target.value)}
          />
        </div>
      </div>

      <p className="estacao-aviso">
        {NOTAS.map((n) => `${n} ${CORES_DA_MUCOSA[n].nome}`).join(' · ')}. De {NOTA_PARA_TRATAR} em
        diante, vermífugo.{' '}
        {palavraDoPapel('matriz', especieId, true).replace(/^./, (l) => l.toUpperCase())} perto do
        parto e filhotes pedem mais atenção.
      </p>

      {!lote ? (
        <p className="estacao-aviso">Escolha o lote para ver os animais.</p>
      ) : (
        <div className="estacao-rolagem" style={{ maxHeight: 520 }}>
          <table className="tabela-quadro estacao-tabela">
            <thead>
              <tr>
                <th>Animal</th>
                <th>Última</th>
                <th>Nota de hoje</th>
                <th>Ovos por grama</th>
              </tr>
            </thead>
            <tbody>
              {doLote.map((l) => (
                <tr key={l.animal_id}>
                  <td>
                    <strong>{l.brinco}</strong> <span className="fraco">{l.categoria}</span>
                  </td>
                  <td>{l.nota ?? '—'}</td>
                  <td>
                    <div
                      role="group"
                      aria-label={`Nota de ${l.brinco}`}
                      style={{ display: 'flex', gap: 4 }}
                    >
                      {NOTAS.map((n) => {
                        const marcada = notas[l.animal_id]?.nota === n;
                        return (
                          <button
                            key={n}
                            type="button"
                            aria-pressed={marcada}
                            title={`Mucosa ${CORES_DA_MUCOSA[n].nome}`}
                            onClick={() => mudar(l.animal_id, { nota: marcada ? undefined : n })}
                            style={{
                              width: 36,
                              height: 36,
                              borderRadius: 10,
                              fontWeight: 700,
                              cursor: 'pointer',
                              border: '1px solid hsl(var(--border))',
                              borderBottom: `4px solid ${CORES_DA_MUCOSA[n].cor}`,
                              background: marcada ? 'hsl(var(--brand))' : 'transparent',
                              color: marcada ? '#fff' : 'hsl(var(--text-main))',
                            }}
                          >
                            {n}
                          </button>
                        );
                      })}
                    </div>
                  </td>
                  <td>
                    <input
                      className="tauze-input"
                      style={{ width: 110 }}
                      inputMode="numeric"
                      placeholder="Se fez exame"
                      aria-label={`Ovos por grama de ${l.brinco}`}
                      value={notas[l.animal_id]?.opg ?? ''}
                      onChange={(e) => mudar(l.animal_id, { opg: e.target.value })}
                    />
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      )}
    </SidePanel>
  );
};
