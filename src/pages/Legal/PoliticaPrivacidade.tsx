import React from 'react';
import { LegalLayout, Secao } from './LegalLayout';
import { PRIVACY_CONTACT_EMAIL, SUBPROCESSADORES } from '../../lib/legal';

export const PoliticaPrivacidade: React.FC = () => (
  <LegalLayout titulo="Política de Privacidade">
    <Secao titulo="1. Quem é quem">
      <p>
        Para os dados dos usuários e da conta (nome, e-mail, documento do titular, cobrança), o
        Tauze é o <strong>controlador</strong>. Para os dados que o Cliente lança no sistema sobre
        seus parceiros, funcionários e operação, o Cliente é o controlador e o Tauze atua como{' '}
        <strong>operador</strong>, tratando-os apenas para prestar o serviço.
      </p>
    </Secao>
    <Secao titulo="2. Dados que tratamos">
      <ul>
        <li>Conta e usuário: nome, e-mail, perfil de acesso, registros de login.</li>
        <li>
          Empresa: razão social, CNPJ/CPF, inscrições, endereço, dados do sócio e do contador.
        </li>
        <li>Parceiros: clientes e fornecedores (nome, CPF/CNPJ, contato, endereço).</li>
        <li>Operação: rebanho, pesagens, sanidade, estoque, financeiro, notas fiscais.</li>
        <li>
          Certificado digital A1 (arquivo e senha), quando o Cliente o cadastra. A senha é
          armazenada cifrada.
        </li>
        <li>Dados técnicos de uso e de erro (ver seção 4).</li>
      </ul>
    </Secao>
    <Secao titulo="3. Para que usamos (bases legais)">
      <p>
        Execução do contrato (prestar o serviço), cumprimento de obrigação legal (guarda de
        registros fiscais e de incidentes), legítimo interesse (segurança, prevenção a fraude e
        melhoria do produto) e consentimento quando exigido. Não vendemos dados pessoais.
      </p>
    </Secao>
    <Secao titulo="4. Análise de uso e monitoramento">
      <p>
        Com o seu aceite, usamos o PostHog para medir o uso do produto (sem gravação de sessão e sem
        e-mail) e, no site público, ferramentas de medição como Google Analytics e Meta Pixel. Sem o
        aceite, nada disso é carregado. Você pode mudar a escolha em{' '}
        <em>Preferências de cookies</em>, no rodapé do site, ou em{' '}
        <em>Perfil &rsaquo; Preferências</em>. O navegador com &quot;Do Not Track&quot; também é
        respeitado. O Sentry é usado para diagnosticar erros (textos da tela mascarados).
      </p>
    </Secao>
    <Secao titulo="5. Com quem compartilhamos">
      <table style={{ width: '100%', borderCollapse: 'collapse', fontSize: 14 }}>
        <thead>
          <tr style={{ textAlign: 'left', borderBottom: '1px solid #cbd5e1' }}>
            <th style={{ padding: '6px 8px' }}>Operador</th>
            <th style={{ padding: '6px 8px' }}>Finalidade</th>
            <th style={{ padding: '6px 8px' }}>Dados</th>
          </tr>
        </thead>
        <tbody>
          {SUBPROCESSADORES.map((s) => (
            <tr key={s.nome} style={{ borderBottom: '1px solid #e2e8f0', verticalAlign: 'top' }}>
              <td style={{ padding: '6px 8px' }}>{s.nome}</td>
              <td style={{ padding: '6px 8px' }}>{s.finalidade}</td>
              <td style={{ padding: '6px 8px' }}>{s.dados}</td>
            </tr>
          ))}
        </tbody>
      </table>
      <p style={{ marginTop: 10 }}>
        Alguns desses operadores podem armazenar dados fora do Brasil (transferência internacional),
        com as salvaguardas previstas na LGPD. Também cumprimos ordem legal de autoridade
        competente.
      </p>
    </Secao>
    <Secao titulo="6. Por quanto tempo guardamos">
      <p>
        Enquanto a conta estiver ativa e, depois do encerramento, pelo prazo necessário para
        obrigações legais (registros fiscais, por exemplo) e defesa em processos. Findo o prazo, os
        dados são eliminados ou anonimizados. O Cliente pode pedir a exportação dos seus dados antes
        do encerramento.
      </p>
      <p>
        <strong>Como funciona o encerramento.</strong> O administrador da conta cancela a assinatura
        em Assinatura &amp; Planos: o acesso segue até o fim do período já pago e, depois, a conta
        fica só para consulta e exportação, com os dados guardados por, no mínimo, 90 dias. A
        qualquer momento (inclusive com a conta cancelada) ele pode baixar todos os dados da empresa
        em um arquivo ZIP com uma planilha por tabela. Com a conta cancelada, pode pedir o
        encerramento: 30 dias depois apagamos todos os dados da empresa e os logins dos usuários que
        não pertencem a outra organização, e até lá é possível desistir.
      </p>
      <p>
        <strong>O que a lei nos obriga a guardar.</strong> Depois da exclusão mantemos apenas o
        registro das cobranças que emitimos ao Cliente (faturas: valores, datas, situação, nome e
        CPF/CNPJ da empresa), pelo prazo legal e fiscal aplicável (em regra, 5 anos) e para defesa
        em processos. Dados operacionais da fazenda (rebanho, financeiro, estoque, notas) são
        apagados.
      </p>
    </Secao>
    <Secao titulo="7. Seus direitos (LGPD, art. 18)">
      <p>
        Você pode pedir confirmação de tratamento, acesso, correção, anonimização, bloqueio ou
        eliminação de dados desnecessários, portabilidade, informação sobre compartilhamento e
        revogação do consentimento. Quando o dado estiver sob controle do Cliente (por exemplo, você
        é parceiro cadastrado por uma fazenda), encaminhamos o pedido ao Cliente responsável.
      </p>
      <p>
        <strong>Canal do titular / encarregado:</strong>{' '}
        {PRIVACY_CONTACT_EMAIL ? (
          <a href={`mailto:${PRIVACY_CONTACT_EMAIL}`}>{PRIVACY_CONTACT_EMAIL}</a>
        ) : (
          <em>canal ainda não configurado (defina VITE_PRIVACY_EMAIL antes de publicar)</em>
        )}
      </p>
    </Secao>
    <Secao titulo="8. Segurança e incidentes">
      <p>
        Isolamos os dados de cada cliente no banco, usamos conexão cifrada, controle de acesso por
        perfil e registro de auditoria. Em caso de incidente com risco relevante, comunicaremos a
        ANPD e os titulares afetados nos prazos da regulamentação.
      </p>
    </Secao>
  </LegalLayout>
);

export default PoliticaPrivacidade;
