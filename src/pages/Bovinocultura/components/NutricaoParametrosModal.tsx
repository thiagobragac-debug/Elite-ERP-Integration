import React, { useEffect, useState } from 'react';
import { useQueryClient } from '@tanstack/react-query';
import toast from 'react-hot-toast';
import { supabase } from '../../../lib/supabase';
import { useNutricaoParametros } from '../../../hooks/useNutricaoParametros';
import type { ExigenciaNutricional, LimitesDieta } from '../../../utils/dietaNutricao';
import { NutricaoDialogo } from './NutricaoDialogo';

interface Props {
  aberto: boolean;
  tenantId: string;
  fazendaId: string | null;
  onClose: () => void;
}

const CAMPOS_LIMITE: [keyof LimitesDieta, string][] = [
  ['ureiaMaxPctMs', 'Ureia máxima (% da MS)'],
  ['fdnMinPctMs', 'FDN mínima (% da MS)'],
  ['volumosoMinPctMs', 'Volumoso mínimo (% da MS)'],
  ['diasAdaptacao', 'Dias de adaptação no confinamento'],
];

const CAMPOS_EXIGENCIA: [keyof ExigenciaNutricional, string][] = [
  ['categoria', 'Categoria'],
  ['peso_min', 'Peso de (kg)'],
  ['peso_max', 'Peso até (kg)'],
  ['gmd_alvo', 'GMD (kg/dia)'],
  ['pb_min', 'PB mín. (%)'],
  ['ndt_min', 'NDT mín. (%)'],
];

const num = (v: string): number | null => {
  const n = Number(v.replace(',', '.'));
  return v.trim() === '' || !Number.isFinite(n) ? null : n;
};

/** BOV-B-17/18: limites de aviso, exigências cadastradas pela fazenda e regra do trato repetido. */
export const NutricaoParametrosModal: React.FC<Props> = ({
  aberto,
  tenantId,
  fazendaId,
  onClose,
}) => {
  const { limites, exigencias, exigirMotivoRepetido, disponivel } = useNutricaoParametros();
  const queryClient = useQueryClient();
  const [campos, setCampos] = useState<Record<string, string>>({});
  const [linhas, setLinhas] = useState<Record<string, string>[]>([]);
  const [exigirMotivo, setExigirMotivo] = useState(false);
  const [salvando, setSalvando] = useState(false);

  useEffect(() => {
    if (!aberto) {
      return;
    }
    const texto = (v: unknown) => (v === null || v === undefined ? '' : String(v));
    // eslint-disable-next-line react-hooks/set-state-in-effect -- carrega os parâmetros ao abrir
    setCampos(Object.fromEntries(CAMPOS_LIMITE.map(([k]) => [k, texto(limites[k])])));
    setLinhas(
      exigencias.map((e) => Object.fromEntries(CAMPOS_EXIGENCIA.map(([k]) => [k, texto(e[k])])))
    );
    setExigirMotivo(exigirMotivoRepetido);
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [aberto, disponivel]);

  if (!aberto) {
    return null;
  }

  const salvar = async () => {
    setSalvando(true);
    try {
      const tabela = () => (supabase as any).from('nutricao_parametros');
      const geral = {
        tenant_id: tenantId,
        fazenda_id: null,
        limites: Object.fromEntries(CAMPOS_LIMITE.map(([k]) => [k, num(campos[k] ?? '')])),
        exigencias: linhas
          .filter((l) => l.categoria?.trim())
          .map((l) => ({
            categoria: l.categoria.trim(),
            ...Object.fromEntries(CAMPOS_EXIGENCIA.slice(1).map(([k]) => [k, num(l[k] ?? '')])),
          })),
        ...(fazendaId ? {} : { exigir_motivo_repetido: exigirMotivo }),
        updated_at: new Date().toISOString(),
      };
      const opts = { onConflict: 'tenant_id,fazenda_id' };
      const { error } = await tabela().upsert(geral, opts);
      if (error) {
        throw error;
      }
      if (fazendaId) {
        const r = await tabela().upsert(
          { tenant_id: tenantId, fazenda_id: fazendaId, exigir_motivo_repetido: exigirMotivo },
          opts
        );
        if (r.error) {
          throw r.error;
        }
      }
      queryClient.invalidateQueries({ queryKey: ['nutricao_parametros'] });
      toast.success('Parâmetros de nutrição salvos.');
      onClose();
    } catch (e: any) {
      toast.error(`Não foi possível salvar: ${e?.message ?? e}`);
    } finally {
      setSalvando(false);
    }
  };

  return (
    <NutricaoDialogo
      titulo="Limites e exigências da nutrição"
      subtitulo="Geram apenas avisos. Os valores iniciais são referências: ajuste com o seu nutricionista. Em branco desliga o aviso."
      confirmar="Salvar"
      ocupado={salvando}
      valido={disponivel}
      onCancel={onClose}
      onConfirm={() => void salvar()}
    >
      {!disponivel && (
        <div role="alert" style={{ fontSize: 13, color: '#f59e0b' }}>
          Recurso ainda não disponível no banco (atualização pendente) ou sem conexão.
        </div>
      )}
      {CAMPOS_LIMITE.map(([k, rotulo]) => (
        <label key={k} className="tauze-label">
          {rotulo}
          <input
            className="tauze-input"
            inputMode="decimal"
            value={campos[k] ?? ''}
            onChange={(e) => setCampos((p) => ({ ...p, [k]: e.target.value }))}
          />
        </label>
      ))}
      <label style={{ display: 'flex', gap: 8, fontSize: 13 }}>
        <input
          type="checkbox"
          checked={exigirMotivo}
          onChange={(e) => setExigirMotivo(e.target.checked)}
        />
        Trato repetido exige motivo{fazendaId ? ' (nesta fazenda)' : ' (padrão da empresa)'}
      </label>
      <strong style={{ fontSize: 13 }}>Exigências por categoria (ex.: BR-Corte, NASEM)</strong>
      {linhas.map((l, i) => (
        <div key={i} style={{ display: 'grid', gridTemplateColumns: '1fr 1fr 1fr', gap: 6 }}>
          {CAMPOS_EXIGENCIA.map(([k, rotulo]) => (
            <input
              key={k}
              className="tauze-input"
              placeholder={rotulo}
              aria-label={`${rotulo} da exigência ${i + 1}`}
              value={l[k] ?? ''}
              onChange={(e) =>
                setLinhas((p) => p.map((x, j) => (j === i ? { ...x, [k]: e.target.value } : x)))
              }
            />
          ))}
          <button
            type="button"
            className="glass-btn secondary"
            onClick={() => setLinhas((p) => p.filter((_, j) => j !== i))}
          >
            Remover
          </button>
        </div>
      ))}
      <button
        type="button"
        className="glass-btn secondary"
        onClick={() => setLinhas((p) => [...p, {}])}
      >
        Adicionar exigência
      </button>
    </NutricaoDialogo>
  );
};
