import React, { useState } from 'react';
import { confirmar } from '../../../lib/dialogos';
import toast from 'react-hot-toast';
import { useQueryClient } from '@tanstack/react-query';
import { supabase } from '../../../lib/supabase';
import { usePermissions } from '../../../hooks/usePermissions';
import { usaKm } from '../../../utils/manutencaoFrota';

interface Props {
  maquina: {
    id: string;
    nome?: string;
    status?: string;
    tipo_medidor?: string | null;
    horimetro_atual?: number | null;
    quilometragem_atual?: number | null;
  };
  /** Devolve ao formulário o que mudou no servidor (situação e leitura). */
  onChanged: (patch: { status?: string; leitura?: number }) => void;
}

const num = (v: string) => Number(String(v).replace(',', '.'));

/** Troca de horímetro/hodômetro (FRO-12) e liberação de máquina bloqueada pelo checklist (FRO-14). */
export const MachineMeterAndRelease: React.FC<Props> = ({ maquina, onChanged }) => {
  const { can } = usePermissions();
  const qc = useQueryClient();
  const km = usaKm(maquina.tipo_medidor);
  const unidade = km ? 'km' : 'h';
  const atual = (km ? maquina.quilometragem_atual : maquina.horimetro_atual) ?? 0;
  const [leitura, setLeitura] = useState('');
  const [motivoTroca, setMotivoTroca] = useState('');
  const [motivoLib, setMotivoLib] = useState('');
  const [salvando, setSalvando] = useState(false);

  const atualizar = () => {
    qc.invalidateQueries({ queryKey: ['machines'] });
    qc.invalidateQueries({ queryKey: ['fleet_dashboard'] });
    qc.invalidateQueries({ queryKey: ['maintenance_orders'] });
  };

  const trocar = async () => {
    const nova = num(leitura);
    if (leitura.trim() === '' || !Number.isFinite(nova) || nova < 0) {
      toast.error('Informe a leitura que o medidor novo mostra agora.');
      return;
    }
    if (!motivoTroca.trim()) {
      toast.error('Informe o motivo da troca.');
      return;
    }
    if (
      !(await confirmar(
        `Registrar a troca do medidor de "${maquina.nome ?? 'máquina'}": de ${atual} ${unidade} para ${nova} ${unidade}? O histórico anterior é mantido e as revisões e os pneus acompanham a nova contagem.`
      ))
    ) {
      return;
    }
    setSalvando(true);
    const { error } = await supabase.rpc('frota_trocar_medidor', {
      p_maquina: maquina.id,
      p_leitura_nova: nova,
      p_motivo: motivoTroca.trim(),
    });
    setSalvando(false);
    if (error) {
      toast.error(`Não foi possível trocar o medidor: ${error.message}`);
      return;
    }
    toast.success('Troca de medidor registrada.');
    setLeitura('');
    setMotivoTroca('');
    onChanged({ leitura: nova });
    atualizar();
  };

  const liberar = async () => {
    if (!motivoLib.trim()) {
      toast.error('Informe quem autorizou e por quê.');
      return;
    }
    setSalvando(true);
    const { error } = await supabase.rpc('frota_liberar_maquina', {
      p_maquina: maquina.id,
      p_motivo: motivoLib.trim(),
    });
    setSalvando(false);
    if (error) {
      toast.error(`Não foi possível liberar a máquina: ${error.message}`);
      return;
    }
    toast.success('Máquina liberada. O motivo ficou registrado.');
    setMotivoLib('');
    onChanged({ status: 'active' });
    atualizar();
  };

  if (!can('frota', 'write')) {
    return null;
  }

  return (
    <div style={{ display: 'flex', flexDirection: 'column', gap: 16, marginBottom: 16 }}>
      {maquina.status === 'broken' && can('frota_manutencao', 'write') && (
        <div className="glass-card" style={{ padding: 16 }} data-testid="liberar-maquina">
          <h4 style={{ margin: '0 0 4px' }}>Máquina bloqueada</h4>
          <p style={{ margin: '0 0 8px', fontSize: '0.85rem' }}>
            Ela foi marcada como Quebrada (checklist reprovado ou avaria). Concluir a ordem de
            serviço corretiva a libera sozinha; para usar antes disso, registre quem autorizou.
          </p>
          <input
            className="tauze-input"
            placeholder="Quem autorizou e por quê"
            value={motivoLib}
            onChange={(e) => setMotivoLib(e.target.value)}
          />
          <button
            type="button"
            className="glass-btn secondary"
            style={{ marginTop: 8 }}
            disabled={salvando}
            onClick={liberar}
          >
            Liberar máquina
          </button>
        </div>
      )}
      <div className="glass-card" style={{ padding: 16 }} data-testid="trocar-medidor">
        <h4 style={{ margin: '0 0 4px' }}>
          Trocar {km ? 'hodômetro' : 'horímetro'} (painel trocado ou zerado)
        </h4>
        <p style={{ margin: '0 0 8px', fontSize: '0.85rem' }}>
          Leitura atual no sistema: {atual} {unidade}. Use só quando o medidor foi trocado ou
          zerado; leitura errada se corrige no lançamento.
        </p>
        <div className="tauze-input-grid">
          <input
            className="tauze-input"
            inputMode="decimal"
            placeholder={`Leitura do medidor novo (${unidade})`}
            value={leitura}
            onChange={(e) => setLeitura(e.target.value)}
          />
          <input
            className="tauze-input"
            placeholder="Motivo (ex.: painel trocado)"
            value={motivoTroca}
            onChange={(e) => setMotivoTroca(e.target.value)}
          />
        </div>
        <button
          type="button"
          className="glass-btn secondary"
          style={{ marginTop: 8 }}
          disabled={salvando}
          onClick={trocar}
        >
          Registrar troca
        </button>
      </div>
    </div>
  );
};
