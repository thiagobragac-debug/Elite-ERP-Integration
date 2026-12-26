import React, { useEffect, useState } from 'react';
import { createPortal } from 'react-dom';
import { motion } from 'framer-motion';
import { X, ShieldCheck } from 'lucide-react';
import toast from 'react-hot-toast';
import {
  buscarCep,
  gerarTokenDeCartao,
  mensagemDoErro,
  pagarFaturaExistente,
  statusDaFatura,
  type DadosPagamento,
} from '../../../utils/cobrancaCliente';
import { validarCartao } from '../../../utils/validarCartao';

// Regra do dono: ninguém sai do site para pagar. Pix e boleto aparecem aqui (QR Code / linha digitável) e o
// cartão é digitado no formulário abaixo, que troca os dados por um token DIRETO com o Pagar.me — o número do
// cartão nunca passa pelo servidor da Tauze nem fica guardado.

const entrada: React.CSSProperties = {
  width: '100%',
  boxSizing: 'border-box',
  padding: '12px 14px',
  borderRadius: 8,
  border: '1px solid hsl(var(--border))',
  background: 'hsl(var(--bg-card))',
  fontSize: 14,
  color: 'hsl(var(--text-main))',
};

const formatarNumero = (v: string) =>
  v
    .replace(/\D/g, '')
    .slice(0, 19)
    .replace(/(.{4})/g, '$1 ')
    .trim();
const formatarValidade = (v: string) => {
  const n = v.replace(/\D/g, '').slice(0, 4);
  return n.length > 2 ? `${n.slice(0, 2)}/${n.slice(2)}` : n;
};

type Etapa = 'form' | 'enviando' | 'processando' | 'pago';

const caixa: React.CSSProperties = {
  width: '100%',
  background: 'hsl(var(--bg-main))',
  padding: 24,
  borderRadius: 16,
  display: 'flex',
  flexDirection: 'column',
  alignItems: 'center',
  border: '1px solid hsl(var(--border))',
};
const campo: React.CSSProperties = {
  flex: 1,
  padding: '10px 12px',
  borderRadius: 8,
  border: '1px solid hsl(var(--border))',
  background: 'hsl(var(--bg-card))',
  fontSize: 12,
  color: 'hsl(var(--text-secondary))',
};
const botaoEscuro: React.CSSProperties = {
  padding: '0 16px',
  background: '#334155',
  color: 'white',
  border: 'none',
  borderRadius: 8,
  fontWeight: 800,
  fontSize: 12,
  cursor: 'pointer',
};
const botaoVerde: React.CSSProperties = {
  width: '100%',
  padding: 14,
  borderRadius: 12,
  background: '#10b981',
  border: 'none',
  color: '#fff',
  fontWeight: 800,
  fontSize: 14,
  cursor: 'pointer',
  display: 'flex',
  alignItems: 'center',
  justifyContent: 'center',
  gap: 8,
};

const CheckoutConteudo = ({
  isOpen,
  onClose,
  transparentData,
  amount,
  faturaId,
  onPago,
}: {
  isOpen: boolean;
  onClose: () => void;
  transparentData: DadosPagamento | null;
  amount: number;
  /** Fatura que está sendo paga (necessária para o cartão e para acompanhar a confirmação). */
  faturaId?: string | null;
  /** Chamado quando a fatura aparece como paga (a tela recarrega os dados). */
  onPago?: () => void;
}) => {
  const [etapa, setEtapa] = useState<Etapa>('form');
  const [erro, setErro] = useState('');
  const [cartao, setCartao] = useState({
    numero: '',
    nome: '',
    validade: '',
    cvv: '',
    telefone: '',
    cep: '',
    rua: '',
    numero_end: '',
    bairro: '',
    cidade: '',
    uf: '',
  });

  // Ao completar o CEP, preenche rua/bairro/cidade/UF (o cliente só confere e informa o número).
  const digitouCep = (valor: string) => {
    const cep = valor.replace(/\D/g, '').slice(0, 8);
    setCartao((c) => ({ ...c, cep }));
    if (cep.length === 8) {
      void buscarCep(cep).then((r) => {
        if (r) {
          setCartao((c) => (c.cep === cep ? { ...c, ...r } : c));
        }
      });
    }
  };

  // Depois de enviar o cartão, acompanha a fatura até o webhook marcá-la como paga.
  useEffect(() => {
    if (!isOpen || etapa !== 'processando' || !faturaId) {
      return;
    }
    let ativo = true;
    let tentativas = 0;
    const id = window.setInterval(async () => {
      tentativas += 1;
      const status = await statusDaFatura(faturaId).catch(() => null);
      if (!ativo) {
        return;
      }
      if (status === 'pago') {
        setEtapa('pago');
        onPago?.();
      } else if (status === 'cancelado' || tentativas >= 45) {
        window.clearInterval(id);
        if (status === 'cancelado') {
          setErro('O pagamento não foi concluído. Gere uma nova cobrança.');
        }
      }
    }, 4000);
    return () => {
      ativo = false;
      window.clearInterval(id);
    };
  }, [isOpen, etapa, faturaId, onPago]);

  const pagarComCartao = async (e: React.FormEvent) => {
    e.preventDefault();
    if (!faturaId || !transparentData?.chavePublica) {
      return;
    }
    const invalido = validarCartao(cartao);
    if (invalido) {
      setErro(invalido);
      return;
    }
    setErro('');
    setEtapa('enviando');
    try {
      const [mes, ano] = cartao.validade.split('/');
      const token = await gerarTokenDeCartao(transparentData.chavePublica, {
        numero: cartao.numero,
        nome: cartao.nome,
        mes: mes ?? '',
        ano: ano ?? '',
        cvv: cartao.cvv,
      });
      await pagarFaturaExistente(faturaId, 'cartao', token, cartao.telefone, {
        cep: cartao.cep,
        rua: cartao.rua,
        numero: cartao.numero_end,
        bairro: cartao.bairro,
        cidade: cartao.cidade,
        uf: cartao.uf,
      });
      // Cobrança aceita: os dados digitados saem da memória da tela.
      setCartao({
        numero: '',
        nome: '',
        validade: '',
        cvv: '',
        telefone: '',
        cep: '',
        rua: '',
        numero_end: '',
        bairro: '',
        cidade: '',
        uf: '',
      });
      setEtapa('processando');
    } catch (err: any) {
      setErro(
        err instanceof Error
          ? err.message
          : await mensagemDoErro(err, 'Não foi possível processar o cartão.')
      );
      setEtapa('form');
    }
  };

  const copiar = (texto: string, msg: string) => {
    navigator.clipboard.writeText(texto);
    toast.success(msg);
  };

  if (!isOpen || !transparentData) {
    return null;
  }
  const d = transparentData;

  return createPortal(
    <div
      role="dialog"
      aria-modal="true"
      aria-label="Pagamento"
      style={{
        position: 'fixed',
        inset: 0,
        zIndex: 99999,
        display: 'flex',
        alignItems: 'center',
        justifyContent: 'center',
        padding: 16,
        background: 'rgba(0,0,0,0.6)',
      }}
    >
      <motion.div
        initial={{ opacity: 0, scale: 0.95, y: 20 }}
        animate={{ opacity: 1, scale: 1, y: 0 }}
        style={{
          width: '100%',
          maxWidth: 440,
          // Formulário de cartão é mais alto que o celular: sem rolagem o botão Pagar ficava fora da tela.
          maxHeight: '100%',
          background: 'hsl(var(--bg-card))',
          border: '1px solid hsl(var(--border))',
          borderRadius: 24,
          overflowX: 'hidden',
          overflowY: 'auto',
          boxShadow: '0 24px 48px -12px rgba(0,0,0,0.5)',
        }}
      >
        <div
          style={{
            padding: 24,
            borderBottom: '1px solid hsl(var(--border))',
            display: 'flex',
            alignItems: 'center',
            justifyContent: 'space-between',
          }}
        >
          <div>
            <h3
              style={{ margin: 0, fontSize: 18, fontWeight: 600, color: 'hsl(var(--text-main))' }}
            >
              Pagamento
            </h3>
            <p style={{ margin: '4px 0 0', fontSize: 14, color: 'hsl(var(--text-secondary))' }}>
              R$ {Number(amount).toFixed(2).replace('.', ',')}
            </p>
          </div>
          <button
            onClick={onClose}
            aria-label="Fechar"
            style={{
              background: 'transparent',
              border: 'none',
              color: 'hsl(var(--text-secondary))',
              cursor: 'pointer',
              padding: 8,
            }}
          >
            <X size={20} />
          </button>
        </div>

        <div
          style={{
            padding: '24px',
            display: 'flex',
            flexDirection: 'column',
            alignItems: 'center',
            gap: 16,
          }}
        >
          {d.pixCode && (
            <div style={caixa}>
              {d.qrCodeBase64 && (
                <img
                  src={d.qrCodeBase64}
                  alt="QR Code Pix"
                  style={{ width: 160, height: 160, marginBottom: 16 }}
                />
              )}
              <p
                style={{
                  margin: '0 0 12px',
                  fontSize: 13,
                  fontWeight: 700,
                  textAlign: 'center',
                  color: 'hsl(var(--text-main))',
                }}
              >
                Escaneie o QR Code ou copie o código Pix
              </p>
              <div style={{ display: 'flex', width: '100%', gap: 8 }}>
                <input
                  readOnly
                  value={d.pixCode}
                  aria-label="Código Pix copia e cola"
                  style={campo}
                />
                <button
                  onClick={() => copiar(d.pixCode!, 'Código Pix copiado!')}
                  style={botaoEscuro}
                >
                  Copiar
                </button>
              </div>
            </div>
          )}

          {d.boletoBarcode && (
            <div style={caixa}>
              <p
                style={{
                  margin: '0 0 12px',
                  fontSize: 13,
                  fontWeight: 700,
                  textAlign: 'center',
                  color: 'hsl(var(--text-main))',
                }}
              >
                Linha digitável do boleto
              </p>
              <div
                style={{
                  display: 'flex',
                  width: '100%',
                  gap: 8,
                  marginBottom: d.boletoPdf ? 16 : 0,
                }}
              >
                <input
                  readOnly
                  value={d.boletoBarcode}
                  aria-label="Linha digitável do boleto"
                  style={campo}
                />
                <button
                  onClick={() => copiar(d.boletoBarcode!, 'Linha digitável copiada!')}
                  style={botaoEscuro}
                >
                  Copiar
                </button>
              </div>
              {d.boletoPdf && (
                <button
                  onClick={() => window.open(d.boletoPdf, '_blank', 'noopener,noreferrer')}
                  style={{
                    ...botaoVerde,
                    background: 'transparent',
                    border: '1px solid hsl(var(--border))',
                    color: 'hsl(var(--text-main))',
                    fontWeight: 600,
                  }}
                >
                  Abrir o boleto em PDF
                </button>
              )}
            </div>
          )}

          {d.requerCartao && d.chavePublica && etapa !== 'processando' && etapa !== 'pago' && (
            <form
              onSubmit={pagarComCartao}
              style={{ ...caixa, alignItems: 'stretch', gap: 12 }}
              autoComplete="off"
            >
              <div style={{ display: 'flex', alignItems: 'center', gap: 8 }}>
                <ShieldCheck size={20} color="#10b981" />
                <p style={{ margin: 0, fontSize: 12, color: 'hsl(var(--text-secondary))' }}>
                  Pagamento seguro. Os dados do cartão vão direto ao processador de pagamento; a
                  Tauze não recebe nem guarda o número do cartão.
                </p>
              </div>
              <input
                aria-label="Número do cartão"
                inputMode="numeric"
                autoComplete="cc-number"
                placeholder="Número do cartão"
                value={cartao.numero}
                onChange={(e) => setCartao({ ...cartao, numero: formatarNumero(e.target.value) })}
                style={entrada}
                required
              />
              <input
                aria-label="Nome impresso no cartão"
                autoComplete="cc-name"
                placeholder="Nome impresso no cartão"
                value={cartao.nome}
                onChange={(e) => setCartao({ ...cartao, nome: e.target.value })}
                style={entrada}
                required
              />
              <div style={{ display: 'flex', gap: 8 }}>
                <input
                  aria-label="Validade (MM/AA)"
                  inputMode="numeric"
                  autoComplete="cc-exp"
                  placeholder="MM/AA"
                  value={cartao.validade}
                  onChange={(e) =>
                    setCartao({ ...cartao, validade: formatarValidade(e.target.value) })
                  }
                  style={entrada}
                  required
                />
                <input
                  aria-label="Código de segurança"
                  inputMode="numeric"
                  autoComplete="cc-csc"
                  placeholder="CVV"
                  value={cartao.cvv}
                  onChange={(e) =>
                    setCartao({ ...cartao, cvv: e.target.value.replace(/\D/g, '').slice(0, 4) })
                  }
                  style={entrada}
                  required
                />
              </div>
              <input
                aria-label="Celular com DDD"
                inputMode="tel"
                autoComplete="tel-national"
                placeholder="Celular com DDD"
                value={cartao.telefone}
                onChange={(e) =>
                  setCartao({
                    ...cartao,
                    telefone: e.target.value.replace(/[^\d()\s-]/g, '').slice(0, 16),
                  })
                }
                style={entrada}
                required
              />
              <p
                style={{
                  margin: '4px 0 0',
                  fontSize: 12,
                  fontWeight: 700,
                  color: 'hsl(var(--text-secondary))',
                }}
              >
                Endereço de cobrança do cartão
              </p>
              <div style={{ display: 'flex', gap: 8 }}>
                <input
                  aria-label="CEP"
                  inputMode="numeric"
                  autoComplete="postal-code"
                  placeholder="CEP"
                  value={cartao.cep}
                  onChange={(e) => digitouCep(e.target.value)}
                  style={entrada}
                  required
                />
                <input
                  aria-label="Número do endereço"
                  autoComplete="off"
                  placeholder="Número"
                  value={cartao.numero_end}
                  onChange={(e) =>
                    setCartao({ ...cartao, numero_end: e.target.value.slice(0, 10) })
                  }
                  style={entrada}
                  required
                />
              </div>
              <input
                aria-label="Rua"
                autoComplete="address-line1"
                placeholder="Rua"
                value={cartao.rua}
                onChange={(e) => setCartao({ ...cartao, rua: e.target.value.slice(0, 80) })}
                style={entrada}
                required
              />
              <input
                aria-label="Bairro"
                placeholder="Bairro"
                value={cartao.bairro}
                onChange={(e) => setCartao({ ...cartao, bairro: e.target.value.slice(0, 60) })}
                style={entrada}
                required
              />
              <div style={{ display: 'flex', gap: 8 }}>
                <input
                  aria-label="Cidade"
                  autoComplete="address-level2"
                  placeholder="Cidade"
                  value={cartao.cidade}
                  onChange={(e) => setCartao({ ...cartao, cidade: e.target.value.slice(0, 60) })}
                  style={{ ...entrada, flex: 3 }}
                  required
                />
                <input
                  aria-label="UF"
                  autoComplete="address-level1"
                  placeholder="UF"
                  value={cartao.uf}
                  onChange={(e) =>
                    setCartao({
                      ...cartao,
                      uf: e.target.value
                        .replace(/[^A-Za-z]/g, '')
                        .slice(0, 2)
                        .toUpperCase(),
                    })
                  }
                  style={{ ...entrada, flex: 1 }}
                  required
                />
              </div>
              {erro && (
                <p role="alert" style={{ margin: 0, fontSize: 12, color: '#ef4444' }}>
                  {erro}
                </p>
              )}
              <button
                type="submit"
                disabled={etapa === 'enviando'}
                style={{ ...botaoVerde, opacity: etapa === 'enviando' ? 0.7 : 1 }}
              >
                {etapa === 'enviando'
                  ? 'Processando...'
                  : `Pagar R$ ${Number(amount).toFixed(2).replace('.', ',')}`}
              </button>
            </form>
          )}

          {etapa === 'processando' && (
            <div style={{ ...caixa, gap: 8 }}>
              <p
                style={{ margin: 0, fontSize: 14, fontWeight: 700, color: 'hsl(var(--text-main))' }}
              >
                Pagamento enviado. Aguardando a confirmação do banco...
              </p>
              <p
                style={{
                  margin: 0,
                  fontSize: 12,
                  textAlign: 'center',
                  color: 'hsl(var(--text-secondary))',
                }}
              >
                Pode levar alguns instantes. Você pode fechar esta janela: sua assinatura é
                atualizada sozinha quando o pagamento for confirmado.
              </p>
            </div>
          )}

          {etapa === 'pago' && (
            <div style={{ ...caixa, gap: 8 }}>
              <ShieldCheck size={36} color="#10b981" />
              <p
                style={{ margin: 0, fontSize: 15, fontWeight: 800, color: 'hsl(var(--text-main))' }}
              >
                Pagamento confirmado!
              </p>
            </div>
          )}

          {!d.pixCode && !d.boletoBarcode && !d.requerCartao && (
            <p
              style={{
                margin: 0,
                fontSize: 13,
                textAlign: 'center',
                color: 'hsl(var(--text-secondary))',
              }}
            >
              Não consegui mostrar o pagamento desta fatura. Feche e tente de novo.
            </p>
          )}

          <p
            style={{
              margin: 0,
              fontSize: 12,
              textAlign: 'center',
              color: 'hsl(var(--text-secondary))',
            }}
          >
            Assim que o pagamento for confirmado, sua assinatura é atualizada sozinha.
          </p>
        </div>
      </motion.div>
    </div>,
    document.body
  );
};

/**
 * Cada abertura (ou outra fatura) monta o conteúdo do zero, então o cartão digitado nunca sobrevive
 * ao fechamento do modal nem passa para outro pagamento.
 */
export const EmbeddedCheckoutModal = (props: React.ComponentProps<typeof CheckoutConteudo>) => {
  if (!props.isOpen || !props.transparentData) {
    return null;
  }
  return <CheckoutConteudo key={props.faturaId ?? 'sem-fatura'} {...props} />;
};
