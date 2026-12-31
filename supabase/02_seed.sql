-- Dados fictícios da empresa "TechFlow" para demonstração.
insert into documents (id, title, category, content) values
('KB-001', 'Limite de requisições na integração CRM-ERP (erro 429)', 'integracao', $d$## Sintoma
O workflow sync-crm-erp falha com o código ERR_429 e a mensagem "Too Many Requests". As falhas aparecem em rajadas, normalmente em horários de grande volume de cadastros.

## Causa provável
A API do ERP aceita no máximo 60 requisições por minuto por token. Quando o lote do CRM passa de 50 registros sem intervalo entre as chamadas, o limite é ultrapassado.

## Procedimento de correção
1. No nó HTTP Request do n8n, ative Batching com 10 itens por lote e intervalo de 12 segundos.
2. Ative Retry On Fail com 3 tentativas e espera de 5 segundos.
3. Confirme nos logs que não há novas ocorrências por 1 hora.
4. Só depois disso reprocesse as execuções com falha.

## Prevenção
Monitore a taxa de falhas. Acima de 10% em 24 horas, abra um incidente de severidade alta para a equipe de Integrações.$d$),
('KB-002', 'Token expirado no gateway de pagamentos (erro 401)', 'autenticacao', $d$## Sintoma
O workflow cobranca-pix falha com ERR_401 e a mensagem "Unauthorized: token expired". Todas as execuções falham a partir de um mesmo momento.

## Causa provável
O token de acesso do gateway de pagamentos vale 90 dias. Não existe renovação automática, então o token vence se ninguém fizer a rotação.

## Procedimento de correção
1. O responsável financeiro gera um novo token no painel do gateway.
2. Atualize a credencial "Gateway Pagamentos" no gerenciador de credenciais do n8n. Nunca cole o token em nós, mensagens ou documentos.
3. Execute uma cobrança de teste de R$ 1,00 no ambiente de homologação.
4. Reprocesse as cobranças pendentes, conferindo antes se não há duplicidade.

## Impacto e severidade
Cobranças paradas afetam o faturamento. Trate como severidade crítica e avise o financeiro em até 15 minutos.$d$),
('KB-003', 'Timeout na emissão de notas fiscais', 'desempenho', $d$## Sintoma
O workflow emissao-nfe falha com ERR_TIMEOUT depois de 30 segundos de espera. O problema é intermitente.

## Causa provável
O serviço da SEFAZ fica lento em horários de pico, principalmente entre 17h e 19h e nos últimos dias do mês.

## Procedimento de correção
1. Consulte a página de disponibilidade da SEFAZ.
2. Aumente o timeout do nó HTTP Request para 60 segundos.
3. Antes de reemitir, consulte a nota pela chave de acesso. A nota pode ter sido autorizada mesmo com timeout, e reemitir geraria duplicidade.

## Contingência
Se a indisponibilidade passar de 2 horas, ative a emissão em contingência (SVC) com aprovação do setor fiscal.$d$),
('KB-004', 'Mensagens não entregues no atendimento via WhatsApp', 'comunicacao', $d$## Sintoma
O workflow atendimento-whatsapp registra ERR_SESSION e clientes relatam que não recebem resposta.

## Causa provável
A sessão do número foi desconectada. Isso ocorre quando o aparelho fica sem internet por mais de 14 dias ou quando a sessão é encerrada manualmente.

## Procedimento de correção
1. Verifique o status da sessão no painel do provedor.
2. Reconecte lendo o QR Code com o aparelho oficial da empresa.
3. Envie uma mensagem de teste para o número interno.

## Prevenção
Configure um alerta de sessão desconectada com verificação a cada 5 minutos.$d$),
('KB-005', 'Falha de validação de dados (erro 422)', 'dados', $d$## Sintoma
Um workflow falha com ERR_422 e a mensagem "Unprocessable Entity". Apenas alguns registros falham, os demais são processados.

## Causa provável
Campos obrigatórios vazios ou em formato inválido. Os casos mais comuns são CPF ou CNPJ com pontuação, telefone sem DDD e data fora do padrão ISO 8601.

## Procedimento de correção
1. Identifique o campo rejeitado no corpo da resposta da API.
2. Normalize os dados com um nó Edit Fields antes do envio.
3. Separe registros inválidos em uma fila de revisão para não travar o lote inteiro.$d$),
('POL-001', 'Política de severidade e escalonamento de incidentes', 'politica', $d$## Níveis de severidade
Crítica: faturamento parado ou perda de dados. Primeira resposta em 15 minutos.
Alta: processo importante degradado, com taxa de falha acima de 10%. Primeira resposta em 1 hora.
Média: falha parcial com alternativa manual. Primeira resposta em 4 horas.
Baixa: impacto pequeno ou estético. Primeira resposta em 1 dia útil.

## Escalonamento
Se a primeira resposta não ocorrer no prazo, o incidente sobe para a coordenação de Operações. Incidentes críticos sem solução em 2 horas são levados à diretoria de Tecnologia.

## Ações que exigem aprovação humana
Reprocessar execuções, abrir incidentes, alterar credenciais e ativar contingência exigem aprovação de um operador autorizado. Sistemas de IA podem recomendar essas ações, mas não executá-las sozinhos.$d$),
('POL-002', 'Boas práticas de segurança para automações', 'politica', $d$## Credenciais
Guarde chaves e tokens somente no gerenciador de credenciais do n8n. Não coloque segredos em nós, logs, mensagens ou repositórios. Faça rotação a cada 90 dias.

## Reprocessamento seguro
Antes de reprocessar, confirme que a causa foi corrigida e que a operação é idempotente. Pagamentos e notas fiscais exigem verificação de duplicidade.

## Dados pessoais
Logs não devem guardar CPF, telefone completo ou conteúdo de conversas de clientes. Mascare os dados antes de registrar.$d$);

insert into incidents (title, category, severity, status, workflow_name, description, root_cause, resolution, opened_at, resolved_at) values
('Rajada de erros 429 na sincronização CRM-ERP', 'integracao', 'alta', 'resolvido', 'sync-crm-erp', 'Falhas em rajada após campanha com 400 novos cadastros.', 'Lote enviado sem intervalo, acima do limite de 60 requisições por minuto.', 'Batching de 10 itens com intervalo de 12 segundos. A configuração foi perdida em uma atualização posterior do workflow.', now() - interval '41 days', now() - interval '41 days' + interval '3 hours'),
('Cobranças Pix paradas por token vencido', 'autenticacao', 'critica', 'resolvido', 'cobranca-pix', 'Todas as cobranças falharam com ERR_401 por 5 horas.', 'Token do gateway venceu após 90 dias sem rotação.', 'Token renovado e credencial atualizada no n8n. Alerta de vencimento ficou pendente.', now() - interval '91 days', now() - interval '91 days' + interval '5 hours'),
('Nota fiscal duplicada após timeout', 'desempenho', 'media', 'resolvido', 'emissao-nfe', 'Nota reemitida depois de timeout, embora a primeira tivesse sido autorizada.', 'Reprocessamento sem consultar a chave de acesso.', 'Nota duplicada cancelada e consulta prévia incluída no procedimento.', now() - interval '28 days', now() - interval '27 days'),
('Sessão do WhatsApp desconectada', 'comunicacao', 'alta', 'resolvido', 'atendimento-whatsapp', 'Clientes sem resposta por 2 horas.', 'Sessão encerrada manualmente no aparelho.', 'Sessão reconectada por QR Code.', now() - interval '16 days', now() - interval '16 days' + interval '2 hours');

-- 7 dias de execuções com padrões de falha distintos por workflow.
insert into execution_logs (workflow_name, status, error_code, message, duration_ms, started_at)
select 'sync-crm-erp',
  case when g < 192 and g % 4 = 0 then 'error' else 'success' end,
  case when g < 192 and g % 4 = 0 then 'ERR_429' end,
  case when g < 192 and g % 4 = 0 then 'Too Many Requests: limite de 60 req/min excedido na API do ERP' end,
  1800 + (g * 37) % 900, now() - g * interval '15 minutes'
from generate_series(0, 671) g
union all
select 'cobranca-pix',
  case when g < 18 then 'error' else 'success' end,
  case when g < 18 then 'ERR_401' end,
  case when g < 18 then 'Unauthorized: token expired' end,
  600 + (g * 53) % 400, now() - g * interval '20 minutes'
from generate_series(0, 503) g
union all
select 'emissao-nfe',
  case when g % 29 = 3 then 'error' else 'success' end,
  case when g % 29 = 3 then 'ERR_TIMEOUT' end,
  case when g % 29 = 3 then 'Tempo limite de 30000 ms excedido ao chamar a SEFAZ' end,
  case when g % 29 = 3 then 30000 else 4200 + (g * 71) % 3000 end, now() - g * interval '30 minutes'
from generate_series(0, 335) g
union all
select 'atendimento-whatsapp', 'success', null, null, 900 + (g * 41) % 700, now() - g * interval '10 minutes'
from generate_series(0, 1007) g;
