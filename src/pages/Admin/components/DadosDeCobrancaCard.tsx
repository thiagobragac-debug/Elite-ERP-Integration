import React, { useCallback, useEffect, useState } from 'react';
import toast from 'react-hot-toast';
import { FileText, Loader2 } from 'lucide-react';
import { supabase } from '../../../lib/supabase';
import { buscarCep } from '../../../utils/cobrancaCliente';
import {
  ENDERECO_VAZIO,
  argumentosDaRpc,
  documentoValido,
  formularioDeTenant,
  validarDadosDeCobranca,
  type DadosDeCobrancaForm,
} from '../../../utils/dadosDeCobranca';
import { formatCpfCnpj } from '../../../utils/validators';
import { UFS } from '../../../utils/contato';

// PCT-02 · SAAS-14 — CPF/CNPJ e dados de cobrança do cliente. O gateway recusa cobrança sem CPF/CNPJ válido, por isso o
// cliente informa aqui antes do primeiro pagamento. Gravado por tenant_atualizar_dados_cobranca (validado no banco).

interface Props {
  tenantId: string;
  /** Avisa a tela se já há um CPF/CNPJ válido salvo (para pedir antes de abrir o pagamento). */
  aoCarregar?: (documentoValido: boolean) => void;
  /** Muda a cada pedido para abrir o bloco (ex.: o pagamento precisa do documento). */
  abrirSinal?: number;
}

export const DadosDeCobrancaCard: React.FC<Props> = ({ tenantId, aoCarregar, abrirSinal = 0 }) => {
  const [form, setForm] = useState<DadosDeCobrancaForm>({
    document: '',
    razaoSocial: '',
    email: '',
    celular: '',
    endereco: { ...ENDERECO_VAZIO },
  });
  const [carregando, setCarregando] = useState(true);
  const [salvando, setSalvando] = useState(false);
  const [salvo, setSalvo] = useState(false);
  const [aberto, setAberto] = useState(false);
  const [erros, setErros] = useState<string[]>([]);

  useEffect(() => {
    let vivo = true;
    (async () => {
      const { data } = await supabase
        .from('tenants')
        .select('document, email, settings')
        .eq('id', tenantId)
        .maybeSingle();
      if (!vivo) {
        return;
      }
      const f = formularioDeTenant(data ?? {});
      setForm({ ...f, document: formatCpfCnpj(f.document) });
      const ok = documentoValido(f.document);
      setSalvo(ok);
      setAberto(!ok);
      setCarregando(false);
      aoCarregar?.(ok);
    })();
    return () => {
      vivo = false;
    };
    // aoCarregar muda a cada render do pai; só a carga inicial importa
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [tenantId]);

  // Pedido do pai para abrir o bloco (ajuste de estado durante a renderização, sem efeito).
  const [sinalVisto, setSinalVisto] = useState(abrirSinal);
  if (abrirSinal !== sinalVisto) {
    setSinalVisto(abrirSinal);
    setAberto(true);
  }

  const mudarEndereco = (campo: keyof DadosDeCobrancaForm['endereco'], valor: string) =>
    setForm((f) => ({ ...f, endereco: { ...f.endereco, [campo]: valor } }));

  const preencherPeloCep = useCallback(async () => {
    const achou = await buscarCep(form.endereco.cep);
    if (achou) {
      setForm((f) => ({ ...f, endereco: { ...f.endereco, ...achou } }));
    }
  }, [form.endereco.cep]);

  const salvar = async (e: React.FormEvent) => {
    e.preventDefault();
    const problemas = validarDadosDeCobranca(form);
    setErros(problemas);
    if (problemas.length > 0) {
      return;
    }
    setSalvando(true);
    try {
      const { error } = await supabase.rpc(
        'tenant_atualizar_dados_cobranca',
        argumentosDaRpc(form, tenantId)
      );
      if (error) {
        throw error;
      }
      toast.success('Dados de cobrança salvos.');
      // Leva o celular ao cliente que já existe no gateway (melhor esforço: não atrapalha o salvar).
      void Promise.resolve(
        supabase.functions?.invoke?.('saas-sync-cliente', { body: { tenant_id: tenantId } })
      ).catch(() => null);
      setSalvo(true);
      setAberto(false);
      aoCarregar?.(true);
    } catch (err: any) {
      toast.error(err?.message || 'Não foi possível salvar os dados de cobrança.');
    } finally {
      setSalvando(false);
    }
  };

  if (carregando) {
    return null;
  }

  return (
    <section
      id="dados-de-cobranca"
      style={{
        marginBottom: 32,
        padding: 20,
        borderRadius: 16,
        background: 'rgba(148, 163, 184, 0.06)',
        border: salvo ? '1px solid rgba(148, 163, 184, 0.2)' : '1px solid #f59e0b',
      }}
    >
      <button
        type="button"
        onClick={() => setAberto((v) => !v)}
        aria-expanded={aberto}
        style={{
          all: 'unset',
          cursor: 'pointer',
          display: 'flex',
          alignItems: 'center',
          gap: 10,
          width: '100%',
        }}
      >
        <FileText size={18} />
        <strong style={{ flex: 1 }}>Dados de cobrança</strong>
        <span style={{ fontSize: 12, color: salvo ? '#00b865' : '#f59e0b', fontWeight: 700 }}>
          {salvo ? 'CPF/CNPJ informado' : 'Falta o CPF ou CNPJ para emitir a cobrança'}
        </span>
      </button>

      {aberto && (
        <form onSubmit={salvar} style={{ marginTop: 16, display: 'grid', gap: 14 }}>
          <p style={{ margin: 0, color: '#64748b', fontSize: 13 }}>
            O CPF ou CNPJ é obrigatório para gerar Pix e boleto. Os demais campos são opcionais.
          </p>
          <div className="tauze-input-grid grid-col-2">
            <div className="tauze-field-group">
              <label className="tauze-label" htmlFor="cobranca-documento">
                CPF ou CNPJ *
              </label>
              <input
                id="cobranca-documento"
                className="tauze-input"
                inputMode="numeric"
                value={form.document}
                onChange={(e) => setForm({ ...form, document: formatCpfCnpj(e.target.value) })}
                placeholder="000.000.000-00"
              />
            </div>
            <div className="tauze-field-group">
              <label className="tauze-label" htmlFor="cobranca-razao">
                Razão social / nome
              </label>
              <input
                id="cobranca-razao"
                className="tauze-input"
                value={form.razaoSocial}
                maxLength={120}
                onChange={(e) => setForm({ ...form, razaoSocial: e.target.value })}
              />
            </div>
          </div>
          <div className="tauze-field-group">
            <label className="tauze-label" htmlFor="cobranca-email">
              E-mail financeiro
            </label>
            <input
              id="cobranca-email"
              className="tauze-input"
              type="email"
              value={form.email}
              onChange={(e) => setForm({ ...form, email: e.target.value })}
              placeholder="financeiro@suafazenda.com.br"
            />
          </div>
          <div className="tauze-field-group">
            <label className="tauze-label" htmlFor="cobranca-celular">
              Celular com DDD
            </label>
            <input
              id="cobranca-celular"
              className="tauze-input"
              inputMode="tel"
              value={form.celular ?? ''}
              onChange={(e) => setForm({ ...form, celular: e.target.value })}
              placeholder="(62) 99999-9999"
            />
          </div>
          <div className="tauze-input-grid grid-col-3">
            <div className="tauze-field-group">
              <label className="tauze-label" htmlFor="cobranca-cep">
                CEP
              </label>
              <input
                id="cobranca-cep"
                className="tauze-input"
                inputMode="numeric"
                value={form.endereco.cep}
                onChange={(e) => mudarEndereco('cep', e.target.value)}
                onBlur={preencherPeloCep}
                placeholder="00000-000"
              />
            </div>
            <div className="tauze-field-group" style={{ gridColumn: 'span 2' }}>
              <label className="tauze-label" htmlFor="cobranca-rua">
                Rua
              </label>
              <input
                id="cobranca-rua"
                className="tauze-input"
                value={form.endereco.rua}
                onChange={(e) => mudarEndereco('rua', e.target.value)}
              />
            </div>
            <div className="tauze-field-group">
              <label className="tauze-label" htmlFor="cobranca-numero">
                Número
              </label>
              <input
                id="cobranca-numero"
                className="tauze-input"
                value={form.endereco.numero}
                onChange={(e) => mudarEndereco('numero', e.target.value)}
              />
            </div>
            <div className="tauze-field-group">
              <label className="tauze-label" htmlFor="cobranca-bairro">
                Bairro
              </label>
              <input
                id="cobranca-bairro"
                className="tauze-input"
                value={form.endereco.bairro}
                onChange={(e) => mudarEndereco('bairro', e.target.value)}
              />
            </div>
            <div className="tauze-field-group">
              <label className="tauze-label" htmlFor="cobranca-cidade">
                Cidade
              </label>
              <input
                id="cobranca-cidade"
                className="tauze-input"
                value={form.endereco.cidade}
                onChange={(e) => mudarEndereco('cidade', e.target.value)}
              />
            </div>
            <div className="tauze-field-group">
              <label className="tauze-label" htmlFor="cobranca-uf">
                UF
              </label>
              <select
                id="cobranca-uf"
                className="tauze-input"
                value={form.endereco.uf}
                onChange={(e) => mudarEndereco('uf', e.target.value)}
              >
                <option value="">UF</option>
                {UFS.map((uf) => (
                  <option key={uf} value={uf}>
                    {uf}
                  </option>
                ))}
              </select>
            </div>
          </div>
          {erros.length > 0 && (
            <ul role="alert" style={{ margin: 0, paddingLeft: 18, color: '#ef4444', fontSize: 13 }}>
              {erros.map((m) => (
                <li key={m}>{m}</li>
              ))}
            </ul>
          )}
          <div>
            <button type="submit" className="primary-btn" disabled={salvando}>
              {salvando ? <Loader2 size={16} className="animate-spin" /> : null} Salvar dados de
              cobrança
            </button>
          </div>
        </form>
      )}
    </section>
  );
};
