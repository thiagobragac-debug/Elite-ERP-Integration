/** ADM-12: importar cadastros e títulos em aberto por planilha (modelo, prévia, relatório e desfazer). */
import { concordar } from '../../lib/concordar';
import React, { useMemo, useState } from 'react';
import { Download, Upload, Undo2 } from 'lucide-react';
import { useQuery, useQueryClient } from '@tanstack/react-query';
import toast from 'react-hot-toast';
import { supabase } from '../../lib/supabase';
import { useTenantFarm } from '../../contexts/TenantContext';
import { useConfirm } from '../../contexts/ConfirmContext';
import { lerPlanilha } from '../../utils/animalImport';
import { chunk } from '../../utils/supabasePaging';
import { getTodayStr } from '../../utils/date';
import {
  IMPORT_CADASTRO_BLOCO,
  IMPORT_CADASTRO_MAX,
  TIPOS_IMPORTACAO,
  modeloImportacao,
  relatorioImportacao,
  validarImportacao,
  type TipoImportacao,
} from '../../utils/cadastroImport';

const INDISPONIVEL = 'A importação ainda não está disponível neste banco.';

function baixar(nome: string, conteudo: string) {
  const url = URL.createObjectURL(new Blob([conteudo], { type: 'text/csv;charset=utf-8' }));
  const a = document.createElement('a');
  a.href = url;
  a.download = nome;
  document.body.appendChild(a);
  a.click();
  a.remove();
  URL.revokeObjectURL(url);
}

const cartao: React.CSSProperties = {
  background: 'hsl(var(--bg-card))',
  border: '1px solid hsl(var(--border))',
  borderRadius: 16,
  padding: 20,
  display: 'flex',
  flexDirection: 'column',
  gap: 14,
};
const linhaBotoes: React.CSSProperties = { display: 'flex', gap: 8, flexWrap: 'wrap' };

export const ImportarPlanilhasTab: React.FC = () => {
  const { activeTenantId, activeFarmId, farms } = useTenantFarm();
  const { confirm } = useConfirm();
  const queryClient = useQueryClient();

  const [tipo, setTipo] = useState<TipoImportacao>('parceiros');
  const [fazendaEscolhida, setFazenda] = useState('');
  const [arquivo, setArquivo] = useState<{ nome: string; matriz: unknown[][] } | null>(null);
  const [progresso, setProgresso] = useState<string | null>(null);
  const [resultado, setResultado] = useState<{
    importados: number;
    falhas: { linha: number; erro: string }[];
    interrompido: string | null;
  } | null>(null);

  const def = TIPOS_IMPORTACAO[tipo];
  const fazendaId = fazendaEscolhida || activeFarmId || (farms.length === 1 ? farms[0].id : '');
  const validacao = useMemo(
    () => (arquivo ? validarImportacao(tipo, arquivo.matriz) : null),
    [arquivo, tipo]
  );
  const validas = (validacao?.linhas ?? []).filter((l) => l.payload);
  const comErro = (validacao?.linhas ?? []).filter((l) => l.erros.length > 0);

  const { data: historico } = useQuery({
    queryKey: ['importacoes-cadastro', activeTenantId],
    enabled: !!activeTenantId,
    retry: false,
    queryFn: async () => {
      const { data, error } = await supabase
        .from('importacoes_cadastro' as any)
        .select('id, tipo, arquivo, ids, created_at')
        .eq('tenant_id', activeTenantId as string)
        .is('desfeita_em', null)
        .order('created_at', { ascending: false })
        .limit(10);
      if (error) {
        throw error;
      }
      return (data || []) as any[];
    },
  });

  const atualizar = () => queryClient.invalidateQueries();

  const limpar = () => {
    setArquivo(null);
    setResultado(null);
  };

  const abrir = async (input: HTMLInputElement) => {
    const file = input.files?.[0];
    input.value = '';
    if (!file) {
      return;
    }
    limpar();
    try {
      const matriz = await lerPlanilha(file);
      if (matriz.length - 1 > IMPORT_CADASTRO_MAX) {
        throw new Error(`Máximo de ${IMPORT_CADASTRO_MAX} linhas por arquivo: divida em partes.`);
      }
      setArquivo({ nome: file.name, matriz });
    } catch (err) {
      toast.error(err instanceof Error ? err.message : 'Não foi possível ler o arquivo.');
    }
  };

  const importar = async () => {
    const lote = crypto.randomUUID();
    const blocos = chunk(
      validas.map((l) => l.payload!),
      IMPORT_CADASTRO_BLOCO
    );
    const res = {
      importados: 0,
      falhas: [] as { linha: number; erro: string }[],
      interrompido: null as string | null,
    };
    for (let i = 0; i < blocos.length; i++) {
      setProgresso(`Importando bloco ${i + 1} de ${blocos.length}…`);
      const { data, error } = await supabase.rpc(
        'rpc_importar_cadastro' as any,
        {
          p_lote: lote,
          p_tipo: tipo,
          p_fazenda: def.usaFazenda ? fazendaId : null,
          p_linhas: blocos[i],
          p_arquivo: arquivo?.nome,
        } as any
      );
      if (error) {
        res.interrompido = error.code === 'PGRST202' ? INDISPONIVEL : error.message;
        break;
      }
      const r = data as unknown as {
        importados: number;
        erros: { linha: number; erro: string }[];
      };
      res.importados += r.importados;
      res.falhas.push(...r.erros);
    }
    setProgresso(null);
    setResultado(res);
    atualizar();
  };

  const desfazer = async (item: any) => {
    const ok = await confirm({
      title: 'Desfazer importação',
      description: concordar(
        `${item.ids.length} registro(s) de "${item.arquivo}" serão excluídos. O que já estiver em uso (baixado ou vinculado) é mantido.`
      ),
      confirmText: 'Desfazer',
      cancelText: 'Voltar',
      variant: 'danger',
    });
    if (!ok) {
      return;
    }
    const { data, error } = await supabase.rpc(
      'rpc_desfazer_importacao' as any,
      { p_lote: item.id } as any
    );
    if (error) {
      toast.error(error.message);
      return;
    }
    const r = data as unknown as { removidos: number; mantidos: number; motivo: string | null };
    if (r.mantidos > 0) {
      toast.error(concordar(`${r.removidos} excluído(s); ${r.mantidos} mantido(s): ${r.motivo}`), {
        duration: 10000,
      });
    } else {
      toast.success(concordar(`${r.removidos} registro(s) excluído(s).`));
    }
    limpar();
    atualizar();
  };

  return (
    <div style={{ display: 'flex', flexDirection: 'column', gap: 16 }}>
      <div style={cartao}>
        <div className="tauze-input-grid grid-col-2">
          <div className="tauze-field-group">
            <label className="tauze-label" htmlFor="imp-tipo">
              O que importar
            </label>
            <select
              id="imp-tipo"
              className="tauze-input"
              value={tipo}
              disabled={!!progresso}
              onChange={(e) => {
                setTipo(e.target.value as TipoImportacao);
                limpar();
              }}
            >
              {Object.entries(TIPOS_IMPORTACAO).map(([k, v]) => (
                <option key={k} value={k}>
                  {v.rotulo}
                </option>
              ))}
            </select>
          </div>
          {def.usaFazenda && (
            <div className="tauze-field-group">
              <label className="tauze-label" htmlFor="imp-fazenda">
                Fazenda de destino *
              </label>
              <select
                id="imp-fazenda"
                className="tauze-input"
                value={fazendaId}
                disabled={!!progresso}
                onChange={(e) => setFazenda(e.target.value)}
              >
                <option value="">Selecione a fazenda…</option>
                {farms.map((f) => (
                  <option key={f.id} value={f.id}>
                    {f.name}
                  </option>
                ))}
              </select>
            </div>
          )}
        </div>
        <p style={{ margin: 0, fontSize: 13, color: 'hsl(var(--text-muted))' }}>
          {def.dica} Colunas obrigatórias:{' '}
          {def.colunas
            .filter((c) => c.obrigatoria)
            .map((c) => c.nome)
            .join(', ')}
          . Arquivo .csv ou .xlsx com até {IMPORT_CADASTRO_MAX.toLocaleString('pt-BR')} linhas.
        </p>
        <div style={linhaBotoes}>
          <button
            type="button"
            className="glass-btn secondary"
            onClick={() => baixar(`modelo_${tipo}.csv`, modeloImportacao(tipo))}
          >
            <Download size={16} /> Baixar modelo
          </button>
          <label className="primary-btn" style={{ cursor: 'pointer' }}>
            <Upload size={16} /> Escolher planilha
            <input
              type="file"
              accept=".csv,.txt,.xlsx"
              hidden
              disabled={!!progresso}
              onChange={(e) => abrir(e.target)}
            />
          </label>
        </div>
      </div>

      {validacao && !resultado && (
        <div style={cartao}>
          <strong>Prévia de {arquivo?.nome}</strong>
          {validacao.faltando.length > 0 ? (
            <p role="alert">
              Faltam colunas na planilha: {validacao.faltando.join(', ')}. Use o modelo.
            </p>
          ) : (
            <span>
              {concordar(
                `${validas.length} linha(s) pronta(s) e ${comErro.length} com erro.${validacao.ignoradas.length > 0 ? ` Colunas ignoradas: ${validacao.ignoradas.join(', ')}.` : ''}`
              )}
            </span>
          )}
          {validacao.linhas.length > 0 && (
            <div style={{ maxHeight: 320, overflow: 'auto' }}>
              <table style={{ width: '100%', fontSize: 12, textAlign: 'left' }}>
                <thead>
                  <tr>
                    <th>Linha</th>
                    <th>Registro</th>
                    <th>Situação</th>
                  </tr>
                </thead>
                <tbody>
                  {[...comErro, ...validas].slice(0, 100).map((l) => (
                    <tr key={l.linha}>
                      <td>{l.linha}</td>
                      <td>{l.rotulo || '—'}</td>
                      <td style={{ color: l.erros.length ? '#ef4444' : '#10b981' }}>
                        {l.erros.join(' ') || 'Pronta'}
                      </td>
                    </tr>
                  ))}
                </tbody>
              </table>
              {validacao.linhas.length > 100 && <small>Mostrando as 100 primeiras.</small>}
            </div>
          )}
          <div style={linhaBotoes}>
            <button
              type="button"
              className="primary-btn"
              disabled={!!progresso || validas.length === 0 || (def.usaFazenda && !fazendaId)}
              onClick={importar}
            >
              {progresso ?? concordar(`Importar ${validas.length} registro(s)`)}
            </button>
            {comErro.length > 0 && (
              <button
                type="button"
                className="glass-btn secondary"
                onClick={() =>
                  baixar(
                    `erros_${tipo}_${getTodayStr()}.csv`,
                    relatorioImportacao(validacao.linhas, [])
                  )
                }
              >
                <Download size={16} /> Relatório de erros
              </button>
            )}
          </div>
        </div>
      )}

      {resultado && validacao && (
        <div style={cartao} role="status">
          <strong>
            {concordar(
              `${resultado.importados} registro(s) importado(s); ${resultado.falhas.length + comErro.length} linha(s) com erro.`
            )}
          </strong>
          {resultado.interrompido && <p role="alert">{resultado.interrompido}</p>}
          {resultado.falhas.slice(0, 20).map((f) => (
            <small key={f.linha}>
              Linha {f.linha}: {f.erro}
            </small>
          ))}
          {resultado.falhas.length + comErro.length > 0 && (
            <div style={linhaBotoes}>
              <button
                type="button"
                className="glass-btn secondary"
                onClick={() =>
                  baixar(
                    `erros_${tipo}_${getTodayStr()}.csv`,
                    relatorioImportacao(validacao.linhas, resultado.falhas)
                  )
                }
              >
                <Download size={16} /> Relatório de erros
              </button>
            </div>
          )}
        </div>
      )}

      {!!historico?.length && (
        <div style={cartao}>
          <strong>Últimas importações</strong>
          {historico.map((h) => (
            <div key={h.id} style={{ display: 'flex', justifyContent: 'space-between', gap: 12 }}>
              <span style={{ fontSize: 13 }}>
                {concordar(
                  `${TIPOS_IMPORTACAO[h.tipo as TipoImportacao]?.rotulo ?? h.tipo} · ${h.arquivo} · ${h.ids.length} registro(s) · ${new Date(h.created_at).toLocaleString('pt-BR')}`
                )}
              </span>
              <button type="button" className="glass-btn secondary" onClick={() => desfazer(h)}>
                <Undo2 size={14} /> Desfazer
              </button>
            </div>
          ))}
        </div>
      )}
    </div>
  );
};
