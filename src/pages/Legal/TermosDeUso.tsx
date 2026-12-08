import React from 'react';
import { LegalLayout, Secao } from './LegalLayout';

export const TermosDeUso: React.FC = () => (
  <LegalLayout titulo="Termos de Uso do Tauze ERP">
    <Secao titulo="1. O serviço">
      <p>
        O Tauze é um sistema de gestão (ERP) para a pecuária e o agronegócio, oferecido por
        assinatura. O contrato é firmado entre a empresa que contrata o serviço (o
        &quot;Cliente&quot;) e o Tauze. Quem cria a conta declara ter poderes para vincular o
        Cliente.
      </p>
    </Secao>
    <Secao titulo="2. Conta e acesso">
      <p>
        O Cliente é responsável pelos usuários que cadastra, pelas permissões que concede e pela
        guarda das senhas. Atividade feita com as credenciais de um usuário é atribuída a ele.
        Recomendamos ativar a verificação em duas etapas (MFA).
      </p>
    </Secao>
    <Secao titulo="3. Dados do Cliente">
      <p>
        Os dados lançados no sistema (rebanho, financeiro, estoque, cadastros de parceiros e
        funcionários) pertencem ao Cliente. O Tauze os trata para prestar o serviço, conforme a
        Política de Privacidade. O Cliente é responsável pela licitude dos dados que insere,
        inclusive dados de terceiros.
      </p>
    </Secao>
    <Secao titulo="4. Uso adequado">
      <p>
        É proibido tentar acessar dados de outros clientes, burlar limites do plano, sobrecarregar o
        serviço ou usá-lo para fins ilícitos. Podemos suspender contas que violem estes termos, com
        aviso prévio sempre que possível.
      </p>
    </Secao>
    <Secao titulo="5. Planos, pagamento e cancelamento">
      <p>
        Preços, ciclos de cobrança e limites estão descritos no plano contratado. O pagamento é
        processado por gateways de terceiros. O Cliente pode cancelar a qualquer momento; o acesso
        segue até o fim do período já pago. Após o encerramento, os dados ficam disponíveis para
        exportação por prazo informado na Política de Privacidade.
      </p>
    </Secao>
    <Secao titulo="6. Responsabilidades e limites">
      <p>
        O sistema apoia decisões, mas não substitui responsável técnico, contador ou
        médico-veterinário. Relatórios fiscais e sanitários (por exemplo LCDPR e movimentação de
        animais) devem ser conferidos por profissional habilitado antes de qualquer entrega a órgão
        oficial. Empregamos esforço razoável para manter o serviço disponível, sem garantir
        funcionamento ininterrupto.
      </p>
    </Secao>
    <Secao titulo="7. Alterações">
      <p>
        Podemos atualizar estes termos. Mudanças relevantes serão comunicadas e a versão vigente
        fica sempre nesta página. O uso após a mudança indica concordância.
      </p>
    </Secao>
    <Secao titulo="8. Foro">
      <p>Fica eleito o foro a ser definido em contrato, na forma da lei brasileira.</p>
    </Secao>
  </LegalLayout>
);

export default TermosDeUso;
