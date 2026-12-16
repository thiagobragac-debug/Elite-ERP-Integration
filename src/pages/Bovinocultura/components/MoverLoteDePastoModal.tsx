import React, { useEffect, useState } from 'react';
import { Trees, Calendar, FileText, Ruler, MapPin } from 'lucide-react';
import toast from 'react-hot-toast';
import { SidePanel } from '../../../components/Layout/SidePanel';
import { SearchableSelect } from '../../../components/Forms/SearchableSelect';
import { DateInput } from '../../../components/Form/DateInput';
import { numeroDoCampo } from '../../../components/Forms/PastureManejoForm';
import { supabase } from '../../../lib/supabase';
import { chaveListaCampo, listaComCache } from '../../../lib/listaComCache';
import {
  enfileirarOuExecutar,
  novaChave,
  type MoverPastoLotePayload,
} from '../../../lib/offlineJobHandlers';
import { JobRejectedError } from '../../../lib/offlineJobs';
import {
  MOTIVOS_REMANEJAMENTO,
  PASTURE_STATUS,
  PASTURE_STATUS_LABEL,
  normalizePastureStatus,
} from '../../../constants/livestock';

interface Props {
  isOpen: boolean;
  onClose: () => void;
  onDone: () => void;
  lote: { id: string; nome: string; pasto_id?: string | null; fazenda_id?: string | null } | null;
  tenantId: string | null;
}

const hojeIso = () =>
  new Date(Date.now() - new Date().getTimezoneOffset() * 60000).toISOString().split('T')[0];

/**
 * REB-02: troca o pasto do lote e leva todos os animais ativos dele (histórico por animal, num passo só).
 * Quem decide se o pasto aceita o gado (reforma, carência, outra fazenda) é o servidor.
 */
export const MoverLoteDePastoModal: React.FC<Props> = ({
  isOpen,
  onClose,
  onDone,
  lote,
  tenantId,
}) => {
  const [pastos, setPastos] = useState<{ id: string; nome: string; status: string }[]>([]);
  const [destino, setDestino] = useState('');
  const [data, setData] = useState(hojeIso());
  const [motivo, setMotivo] = useState('');
  const [alturaSaida, setAlturaSaida] = useState('');
  const [alturaEntrada, setAlturaEntrada] = useState('');
  const [descansar, setDescansar] = useState(true);
  const [salvando, setSalvando] = useState(false);

  useEffect(() => {
    if (!isOpen || !lote || !tenantId) {
      return;
    }
    // eslint-disable-next-line react-hooks/set-state-in-effect -- reinicia o formulário a cada abertura do painel
    setDestino('');
    setData(hojeIso());
    setMotivo('');
    setAlturaSaida('');
    setAlturaEntrada('');
    setDescansar(true);
    let ativo = true;
    (async () => {
      let q = supabase
        .from('pastos')
        .select('id, nome, status')
        .eq('tenant_id', tenantId)
        .is('deleted_at', null)
        .order('nome');
      if (lote.fazenda_id) {
        q = q.eq('fazenda_id', lote.fazenda_id);
      }
      // REB-45: sem sinal, usa a última cópia dos pastos guardada no aparelho.
      const { data: rows, doCache } = await listaComCache<{
        id: string;
        nome: string;
        status: string;
      }>(chaveListaCampo('pastos_do_lote', tenantId, lote.fazenda_id), () => q);
      if (!ativo) {
        return;
      }
      if (!rows) {
        toast.error('Não foi possível carregar os pastos.');
        return;
      }
      if (doCache) {
        toast('Sem sinal: pastos guardados neste aparelho.', { icon: '📴' });
      }
      setPastos(rows);
    })();
    return () => {
      ativo = false;
    };
  }, [isOpen, lote, tenantId]);

  // Uma chave por confirmação: reenviar (rede caiu depois de gravar) não repete a troca de pasto.
  const chaveRef = React.useRef<string>(novaChave());

  const submit = async () => {
    if (!lote) {
      return;
    }
    if (!destino) {
      toast.error('Escolha o pasto de destino.');
      return;
    }
    if (!motivo) {
      toast.error('Informe o motivo.');
      return;
    }
    if (data > hojeIso()) {
      toast.error('A data não pode ser futura.');
      return;
    }
    setSalvando(true);
    try {
      const payload: MoverPastoLotePayload = {
        chave: chaveRef.current,
        loteId: lote.id,
        pastoDestino: destino,
        data,
        motivo,
        alturaSaidaCm: lote.pasto_id ? numeroDoCampo(alturaSaida) : null,
        alturaEntradaCm: numeroDoCampo(alturaEntrada),
        origemDescanso: descansar,
      };
      // Com sinal grava na hora; sem sinal fica guardado no aparelho e sobe sozinho (mesma chave).
      const r = await enfileirarOuExecutar('mover_pasto_lote', {
        tenantId: tenantId ?? '',
        chave: payload.chave,
        label: `Lote "${lote.nome}" para outro pasto`,
        payload,
      });
      // Nova chave só depois de enviar: o ref pertence a este envio.
      // eslint-disable-next-line require-atomic-updates
      chaveRef.current = novaChave();
      if (r === 'queued') {
        toast(
          'Sem sinal: a troca de pasto do lote ficou guardada neste aparelho e será enviada depois.',
          {
            icon: '📴',
          }
        );
      } else {
        toast.success(`Lote "${lote.nome}" movido de pasto.`);
      }
      onDone();
      onClose();
    } catch (err: unknown) {
      toast.error(
        err instanceof JobRejectedError
          ? err.message
          : (err as { message?: string })?.message || 'Erro ao mover o lote de pasto.'
      );
    } finally {
      setSalvando(false);
    }
  };

  return (
    <SidePanel
      size="medium"
      isOpen={isOpen}
      onClose={onClose}
      onSubmit={(e: React.FormEvent) => {
        e.preventDefault();
        submit();
      }}
      title="Mover lote de pasto"
      subtitle={lote ? `Lote ${lote.nome}: leva todos os animais ativos para o novo pasto.` : ''}
      icon={Trees}
      loading={salvando}
      submitLabel="Mover lote"
    >
      <section className="tauze-form-section">
        <div className="tauze-input-grid grid-col-2">
          <div className="tauze-field-group" style={{ gridColumn: 'span 2' }}>
            <label className="tauze-label">
              <MapPin size={14} /> Pasto de destino
            </label>
            <SearchableSelect
              value={destino}
              onChange={(v: string) => setDestino(v)}
              options={[
                { value: '', label: 'Selecione o pasto...' },
                ...pastos
                  .filter(
                    (p) =>
                      p.id !== lote?.pasto_id &&
                      normalizePastureStatus(p.status || '') !== PASTURE_STATUS.RENOVATION
                  )
                  .map((p) => ({
                    value: p.id,
                    label: `${p.nome} — ${PASTURE_STATUS_LABEL[normalizePastureStatus(p.status || '')] ?? p.status}`,
                  })),
              ]}
            />
          </div>
          <div className="tauze-field-group">
            <label className="tauze-label">
              <Calendar size={14} /> Data da mudança
            </label>
            <DateInput
              className="tauze-input"
              type="date"
              value={data}
              max={hojeIso()}
              onChange={(e) => setData(e.target.value)}
              required
            />
          </div>
          <div className="tauze-field-group">
            <label className="tauze-label">
              <FileText size={14} /> Motivo
            </label>
            <SearchableSelect
              value={motivo}
              onChange={(v: string) => setMotivo(v)}
              options={[
                { value: '', label: 'Selecione o motivo...' },
                ...MOTIVOS_REMANEJAMENTO.map((m) => ({ value: m, label: m })),
              ]}
            />
          </div>
          <div className="tauze-field-group">
            <label className="tauze-label">
              <Ruler size={14} /> Altura na saída (cm, opcional)
            </label>
            <input
              type="text"
              inputMode="decimal"
              className="tauze-input"
              disabled={!lote?.pasto_id}
              value={alturaSaida}
              onChange={(e) => setAlturaSaida(e.target.value)}
            />
          </div>
          <div className="tauze-field-group">
            <label className="tauze-label">
              <Ruler size={14} /> Altura na entrada (cm, opcional)
            </label>
            <input
              type="text"
              inputMode="decimal"
              className="tauze-input"
              value={alturaEntrada}
              onChange={(e) => setAlturaEntrada(e.target.value)}
            />
          </div>
          {lote?.pasto_id && (
            <label
              style={{
                gridColumn: 'span 2',
                display: 'flex',
                gap: 8,
                alignItems: 'center',
                fontSize: 12,
              }}
            >
              <input
                type="checkbox"
                style={{ width: 'auto' }}
                checked={descansar}
                onChange={(e) => setDescansar(e.target.checked)}
              />
              Se o pasto de origem ficar vazio, colocá-lo em descanso.
            </label>
          )}
        </div>
      </section>
    </SidePanel>
  );
};
