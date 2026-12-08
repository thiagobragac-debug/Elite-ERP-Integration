import React, { useMemo, useState } from 'react';
import { useMutation, useQueryClient } from '@tanstack/react-query';
import { CheckCircle, Edit3, AlertCircle, Plus, Trash2, Users } from 'lucide-react';
import toast from 'react-hot-toast';
import { supabase } from '../../../lib/supabase';
import { SidePanel } from '../../../components/Layout/SidePanel';
import { EmptyState } from '../../../components/Feedback/EmptyState';
import { useConfirm } from '../../../contexts/ConfirmContext';
import { TIPO_CONTRAPARTE_LABEL } from './utils/lcdprFileBuilder';
import {
  maskCpfCnpj,
  parsePercentual,
  resumirSomaImovel,
  soDigitos,
  validarTerceiro,
  type ErrosTerceiro,
  type TerceiroCadastro,
} from '../../../utils/lcdprCadastro';

interface FazendaRow {
  id: string;
  nome: string;
  tipo_exploracao?: number | null;
  participacao_pct?: number | null;
}

interface TerceiroRow {
  id: string;
  tenant_id: string;
  fazenda_id: string;
  tipo_contraparte: number;
  cpf_cnpj: string;
  nome: string;
  percentual: number;
}

interface Props {
  tenantId: string;
  fazendas: FazendaRow[];
  terceiros: TerceiroRow[];
  /** fazenda ativa no seletor global (pré-seleciona o imóvel) */
  fazendaAtivaId?: string | null;
}

const FORM_VAZIO = { tipo_contraparte: '1', cpf_cnpj: '', nome: '', percentual: '' };

const fmtPerc = (n: number) => `${n.toFixed(2).replace('.', ',')}%`;

export const LCDPRTerceiros: React.FC<Props> = ({
  tenantId,
  fazendas,
  terceiros,
  fazendaAtivaId,
}) => {
  const queryClient = useQueryClient();
  const { confirm } = useConfirm();
  const [escolhida, setFazendaId] = useState<string>('');
  const [modalAberto, setModalAberto] = useState(false);
  const [editando, setEditando] = useState<TerceiroRow | null>(null);
  const [form, setForm] = useState(FORM_VAZIO);
  const [erros, setErros] = useState<ErrosTerceiro>({});

  // Imóvel selecionado: o escolhido na lista; senão o da fazenda ativa; senão o primeiro.
  const fazendaId = fazendas.some((f) => f.id === escolhida)
    ? escolhida
    : ((fazendas.find((f) => f.id === fazendaAtivaId) ?? fazendas[0])?.id ?? '');

  const fazenda = fazendas.find((f) => f.id === fazendaId) ?? null;
  const doImovel = useMemo(
    () =>
      terceiros
        .filter((t) => t.fazenda_id === fazendaId)
        .sort((a, b) => a.nome.localeCompare(b.nome, 'pt-BR')),
    [terceiros, fazendaId]
  );
  const soma = resumirSomaImovel(fazenda?.participacao_pct, doImovel);
  const exigeTerceiros =
    !!fazenda && (Number(fazenda.tipo_exploracao ?? 1) !== 1 || soma.declarante < 100);

  const invalidar = () =>
    queryClient.invalidateQueries({ queryKey: ['lcdpr_terceiros', tenantId] });

  const salvar = useMutation({
    mutationFn: async () => {
      const dados = {
        tipo_contraparte: Number(form.tipo_contraparte),
        cpf_cnpj: soDigitos(form.cpf_cnpj),
        nome: form.nome.trim(),
        percentual: parsePercentual(form.percentual),
      };
      const { error } = editando
        ? await supabase
            .from('lcdpr_terceiros')
            .update(dados)
            .eq('id', editando.id)
            .eq('tenant_id', tenantId)
        : await supabase
            .from('lcdpr_terceiros')
            .insert([{ ...dados, tenant_id: tenantId, fazenda_id: fazendaId }]);
      if (error) {
        throw error;
      }
    },
    onSuccess: () => {
      invalidar();
      setModalAberto(false);
      toast.success(editando ? 'Terceiro atualizado.' : 'Terceiro cadastrado.');
    },
    onError: (err: { message?: string }) => {
      toast.error(`Erro ao salvar o terceiro: ${err.message ?? 'erro desconhecido'}`);
    },
  });

  const excluir = useMutation({
    mutationFn: async (id: string) => {
      const { error } = await supabase
        .from('lcdpr_terceiros')
        .delete()
        .eq('id', id)
        .eq('tenant_id', tenantId);
      if (error) {
        throw error;
      }
    },
    onSuccess: () => {
      invalidar();
      toast.success('Terceiro excluído.');
    },
    onError: (err: { message?: string }) => {
      toast.error(`Erro ao excluir o terceiro: ${err.message ?? 'erro desconhecido'}`);
    },
  });

  const abrirNovo = () => {
    setEditando(null);
    setForm(FORM_VAZIO);
    setErros({});
    setModalAberto(true);
  };

  const abrirEdicao = (t: TerceiroRow) => {
    setEditando(t);
    setForm({
      tipo_contraparte: String(t.tipo_contraparte),
      cpf_cnpj: maskCpfCnpj(t.cpf_cnpj),
      nome: t.nome,
      percentual: String(t.percentual).replace('.', ','),
    });
    setErros({});
    setModalAberto(true);
  };

  const enviar = (e: React.FormEvent) => {
    e.preventDefault();
    const encontrados = validarTerceiro({ ...form, id: editando?.id ?? null }, doImovel);
    setErros(encontrados);
    if (Object.keys(encontrados).length > 0) {
      toast.error('Corrija os campos destacados.');
      return;
    }
    salvar.mutate();
  };

  const confirmarExclusao = async (t: TerceiroRow) => {
    const ok = await confirm({
      title: 'Atenção',
      description: `Excluir "${t.nome}" dos terceiros deste imóvel?`,
      confirmText: 'Confirmar',
      cancelText: 'Cancelar',
      variant: 'danger',
    });
    if (ok) {
      excluir.mutate(t.id);
    }
  };

  const msgErro = (campo: keyof ErrosTerceiro) =>
    erros[campo] ? (
      <small
        role="alert"
        data-testid={`erro-${campo}`}
        style={{ display: 'block', marginTop: 4, fontSize: 11, color: '#ef4444' }}
      >
        {erros[campo]}
      </small>
    ) : null;

  const card: React.CSSProperties = {
    background: 'hsl(var(--bg-card))',
    border: '1px solid hsl(var(--border))',
    borderRadius: 20,
    overflow: 'hidden',
  };

  if (fazendas.length === 0) {
    return (
      <div style={card}>
        <EmptyState
          title="Nenhuma fazenda cadastrada"
          description="Cadastre a fazenda (imóvel rural) em Administração > Empresas e Fazendas para informar os terceiros."
          icon={Users}
        />
      </div>
    );
  }

  return (
    <div style={{ display: 'flex', flexDirection: 'column', gap: 16 }}>
      <div style={{ ...card, padding: 20 }}>
        <div style={{ display: 'flex', gap: 16, alignItems: 'flex-end', flexWrap: 'wrap' }}>
          <div className="tauze-field-group" style={{ minWidth: 260 }}>
            <label className="tauze-label">Imóvel rural (fazenda)</label>
            <select
              className="tauze-input"
              data-testid="terceiros-fazenda"
              value={fazendaId}
              onChange={(e) => setFazendaId(e.target.value)}
            >
              {fazendas.map((f) => (
                <option key={f.id} value={f.id}>
                  {f.nome}
                </option>
              ))}
            </select>
          </div>
          <button
            className="primary-btn"
            style={{ marginLeft: 'auto' }}
            onClick={abrirNovo}
            disabled={!fazendaId}
          >
            <Plus size={16} /> Novo terceiro
          </button>
        </div>
        <p
          style={{
            margin: '12px 0 0',
            fontSize: 12,
            lineHeight: 1.5,
            color: 'hsl(var(--text-muted))',
          }}
        >
          Registro 0045: condôminos, arrendadores, parceiros e comodantes do imóvel. É obrigatório
          quando a exploração não é individual ou a participação do declarante é menor que 100%.
        </p>
        <div
          data-testid="terceiros-resumo"
          style={{ display: 'flex', gap: 24, flexWrap: 'wrap', marginTop: 14, fontSize: 13 }}
        >
          <span>
            Declarante: <strong>{fmtPerc(soma.declarante)}</strong>
          </span>
          <span>
            Terceiros: <strong>{fmtPerc(soma.terceiros)}</strong>
          </span>
          <span style={{ color: soma.excede ? '#ef4444' : undefined }}>
            Total: <strong>{fmtPerc(soma.total)}</strong>
          </span>
        </div>
        {soma.diferenteDe100 && doImovel.length > 0 && (
          <div
            role="status"
            style={{
              display: 'flex',
              gap: 8,
              marginTop: 10,
              fontSize: 12,
              color: '#b45309',
              alignItems: 'center',
            }}
          >
            <AlertCircle size={15} />
            Declarante + terceiros somam {fmtPerc(soma.total)}; o esperado é 100% (o arquivo sai com
            aviso).
          </div>
        )}
        {exigeTerceiros && doImovel.length === 0 && (
          <div
            role="status"
            style={{
              display: 'flex',
              gap: 8,
              marginTop: 10,
              fontSize: 12,
              color: '#ef4444',
              alignItems: 'center',
            }}
          >
            <AlertCircle size={15} />
            Este imóvel exige terceiros no 0045 (exploração não individual ou participação menor que
            100%), e nenhum foi cadastrado.
          </div>
        )}
      </div>

      <div style={card}>
        {doImovel.length === 0 ? (
          <EmptyState
            title="Nenhum terceiro neste imóvel"
            description='Use "Novo terceiro" se há condôminos, arrendadores, parceiros ou comodantes.'
            icon={Users}
          />
        ) : (
          <table style={{ width: '100%', borderCollapse: 'collapse' }}>
            <thead>
              <tr
                style={{
                  borderBottom: '1px solid hsl(var(--border))',
                  background: 'hsl(var(--bg-main))',
                }}
              >
                {['Tipo', 'Nome / Razão social', 'CPF/CNPJ', 'Percentual', ''].map((h) => (
                  <th
                    key={h || 'acoes'}
                    style={{
                      padding: '12px 16px',
                      textAlign: 'left',
                      fontSize: 11,
                      fontWeight: 800,
                      color: 'hsl(var(--text-muted))',
                      textTransform: 'uppercase',
                      letterSpacing: '0.06em',
                    }}
                  >
                    {h}
                  </th>
                ))}
              </tr>
            </thead>
            <tbody>
              {doImovel.map((t) => (
                <tr key={t.id} style={{ borderBottom: '1px solid hsl(var(--border))' }}>
                  <td style={{ padding: '12px 16px', fontSize: 13 }}>
                    {TIPO_CONTRAPARTE_LABEL[t.tipo_contraparte as 1 | 2 | 3 | 4 | 5] ?? '-'}
                  </td>
                  <td style={{ padding: '12px 16px', fontSize: 13, fontWeight: 600 }}>{t.nome}</td>
                  <td style={{ padding: '12px 16px', fontSize: 13 }}>{maskCpfCnpj(t.cpf_cnpj)}</td>
                  <td style={{ padding: '12px 16px', fontSize: 13, fontWeight: 700 }}>
                    {fmtPerc(Number(t.percentual))}
                  </td>
                  <td style={{ padding: '12px 16px' }}>
                    <div style={{ display: 'flex', gap: 6, justifyContent: 'flex-end' }}>
                      <button
                        aria-label={`Editar ${t.nome}`}
                        onClick={() => abrirEdicao(t)}
                        style={{
                          width: 30,
                          height: 30,
                          borderRadius: 8,
                          border: '1px solid hsl(var(--border))',
                          background: 'transparent',
                          cursor: 'pointer',
                          display: 'flex',
                          alignItems: 'center',
                          justifyContent: 'center',
                          color: 'hsl(var(--brand))',
                        }}
                      >
                        <Edit3 size={14} />
                      </button>
                      <button
                        aria-label={`Excluir ${t.nome}`}
                        onClick={() => confirmarExclusao(t)}
                        style={{
                          width: 30,
                          height: 30,
                          borderRadius: 8,
                          border: '1px solid #ef444430',
                          background: 'transparent',
                          cursor: 'pointer',
                          display: 'flex',
                          alignItems: 'center',
                          justifyContent: 'center',
                          color: '#ef4444',
                        }}
                      >
                        <Trash2 size={14} />
                      </button>
                    </div>
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
        )}
      </div>

      <SidePanel
        isOpen={modalAberto}
        onClose={() => setModalAberto(false)}
        onSubmit={enviar}
        title={editando ? 'Editar terceiro' : 'Novo terceiro'}
        subtitle={`Registro 0045 · ${fazenda?.nome ?? ''}`}
        icon={Users}
        size="medium"
        loading={salvar.isPending}
        submitLabel={editando ? 'Salvar Alterações' : 'Adicionar Terceiro'}
        iconSubmit={CheckCircle}
      >
        <div className="tauze-input-grid grid-col-2">
          <div className="tauze-field-group full-width" style={{ gridColumn: '1/-1' }}>
            <label className="tauze-label">Tipo de contraparte</label>
            <select
              className="tauze-input"
              data-testid="terceiro-tipo"
              value={form.tipo_contraparte}
              onChange={(e) => setForm((f) => ({ ...f, tipo_contraparte: e.target.value }))}
            >
              {Object.entries(TIPO_CONTRAPARTE_LABEL).map(([cod, rotulo]) => (
                <option key={cod} value={cod}>
                  {cod} - {rotulo}
                </option>
              ))}
            </select>
            {msgErro('tipo_contraparte')}
          </div>
          <div className="tauze-field-group full-width" style={{ gridColumn: '1/-1' }}>
            <label className="tauze-label">Nome / Razão social</label>
            <input
              type="text"
              className="tauze-input"
              data-testid="terceiro-nome"
              maxLength={100}
              value={form.nome}
              onChange={(e) => setForm((f) => ({ ...f, nome: e.target.value }))}
            />
            {msgErro('nome')}
          </div>
          <div className="tauze-field-group">
            <label className="tauze-label">CPF / CNPJ</label>
            <input
              type="text"
              inputMode="numeric"
              className="tauze-input"
              data-testid="terceiro-doc"
              placeholder="000.000.000-00"
              value={form.cpf_cnpj}
              onChange={(e) => setForm((f) => ({ ...f, cpf_cnpj: maskCpfCnpj(e.target.value) }))}
            />
            {msgErro('cpf_cnpj')}
          </div>
          <div className="tauze-field-group">
            <label className="tauze-label">Percentual (%)</label>
            <input
              type="text"
              inputMode="decimal"
              className="tauze-input"
              data-testid="terceiro-percentual"
              placeholder="Ex: 50"
              value={form.percentual}
              onChange={(e) => setForm((f) => ({ ...f, percentual: e.target.value }))}
            />
            {msgErro('percentual') ?? (
              <small
                style={{
                  display: 'block',
                  marginTop: 4,
                  fontSize: 11,
                  fontStyle: 'italic',
                  color: 'hsl(var(--text-muted))',
                }}
              >
                Restam{' '}
                {fmtPerc(
                  Math.max(
                    0,
                    100 -
                      resumirSomaImovel(
                        fazenda?.participacao_pct,
                        doImovel.filter((t) => t.id !== editando?.id) as TerceiroCadastro[]
                      ).terceiros
                  )
                )}{' '}
                para terceiros neste imóvel.
              </small>
            )}
          </div>
        </div>
      </SidePanel>
    </div>
  );
};
