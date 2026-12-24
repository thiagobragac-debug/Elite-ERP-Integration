import React, { useState } from 'react';
import toast from 'react-hot-toast';
import { useQueryClient } from '@tanstack/react-query';
import { supabase } from '../../../lib/supabase';
import { useTenant } from '../../../contexts/TenantContext';
import { getTodayStr } from '../../../utils/date';
import { CampoNumero } from '../../../components/Form/CampoNumero';
import { traduzErroEstoque } from '../../../lib/estoqueErros';
import { motivoDaLeitura } from '../utils/leituraMedidor';

/** FRO-16: o operador avisa o defeito do campo e a OS corretiva nasce para o gestor tratar. */
export const DefeitoCampo: React.FC<{
  maquinaId: string;
  responsavel: string;
  onVoltar: () => void;
}> = ({ maquinaId, responsavel, onVoltar }) => {
  const { activeTenantId } = useTenant();
  const queryClient = useQueryClient();
  const [descricao, setDescricao] = useState('');
  const [leitura, setLeitura] = useState('');
  const [parada, setParada] = useState(false);
  const [enviando, setEnviando] = useState(false);

  const enviar = async () => {
    if (!maquinaId) {
      toast.error('Escolha a máquina.');
      return;
    }
    if (!descricao.trim()) {
      toast.error('Descreva o defeito.');
      return;
    }
    setEnviando(true);
    try {
      const { data: maq, error: eMaq } = await supabase
        .from('maquinas')
        .select('fazenda_id, tipo_medidor, horimetro_atual, quilometragem_atual')
        .eq('id', maquinaId)
        .single();
      if (eMaq) {
        throw eMaq;
      }
      const leituraMotivo = await motivoDaLeitura({
        maquinaId,
        data: getTodayStr(),
        leitura: leitura === '' ? null : Number(leitura),
        maquina: maq,
      });
      const { data: res, error } = await supabase.rpc('salvar_manutencao_frota', {
        payload: {
          tenant_id: activeTenantId,
          fazenda_id: maq?.fazenda_id ?? null,
          maquina_id: maquinaId,
          tipo: 'corretiva',
          tipo_manutencao: 'corretiva',
          descricao: descricao.trim(),
          data_inicio: getTodayStr(),
          // parada: a máquina passa a constar como em manutenção
          status: parada ? 'in_progress' : 'open',
          responsavel: responsavel.trim() || null,
          valor_medidor: leitura === '' ? null : Number(leitura),
          ...(leituraMotivo ? { leitura_motivo: leituraMotivo } : {}),
        },
      });
      if (error) {
        throw error;
      }
      if (res && res.success === false) {
        throw new Error(res.error || 'não foi possível abrir a OS.');
      }
      queryClient.invalidateQueries();
      toast.success('Defeito avisado. A ordem de serviço foi aberta.');
      onVoltar();
    } catch (err: any) {
      toast.error(
        `Não foi possível avisar: ${err?.message ? traduzErroEstoque(err.message) : 'sem conexão'}`
      );
    } finally {
      setEnviando(false);
    }
  };

  return (
    <div>
      <label style={{ display: 'block', marginBottom: 12 }}>
        <span className="tauze-label">O que aconteceu</span>
        <textarea
          className="tauze-input tauze-textarea"
          rows={4}
          style={{ fontSize: 18 }}
          value={descricao}
          onChange={(e) => setDescricao(e.target.value)}
        />
      </label>
      <label style={{ display: 'block', marginBottom: 12 }}>
        <span className="tauze-label">Leitura do horímetro ou odômetro (opcional)</span>
        <CampoNumero
          casas={1}
          className="tauze-input"
          min="0"
          style={{ minHeight: 52, fontSize: 18 }}
          value={leitura}
          onChange={(e) => setLeitura(e.target.value)}
        />
      </label>
      <label style={{ display: 'flex', gap: 10, alignItems: 'center', marginBottom: 16 }}>
        <input type="checkbox" checked={parada} onChange={(e) => setParada(e.target.checked)} />
        <span>A máquina está parada</span>
      </label>
      <button
        className="primary-btn"
        style={{ width: '100%', minHeight: 56, fontSize: 18 }}
        onClick={enviar}
        disabled={enviando}
      >
        {enviando ? 'Enviando...' : 'Avisar defeito'}
      </button>
      <button
        className="glass-btn secondary"
        style={{ width: '100%', minHeight: 48, marginTop: 8 }}
        onClick={onVoltar}
      >
        Voltar
      </button>
    </div>
  );
};
