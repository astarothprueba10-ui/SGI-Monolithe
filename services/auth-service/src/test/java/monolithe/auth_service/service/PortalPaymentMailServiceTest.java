package monolithe.auth_service.service;
import static org.junit.jupiter.api.Assertions.*;
import static org.mockito.Mockito.*;
import jakarta.mail.internet.MimeMessage;
import java.math.BigDecimal;
import java.time.LocalDate;
import java.time.OffsetDateTime;
import java.util.Optional;
import monolithe.auth_service.repository.PortalPaymentMailRepository;
import monolithe.auth_service.repository.PortalPaymentMailRepository.Aviso;
import org.junit.jupiter.api.Test;
import org.mockito.ArgumentCaptor;
import org.springframework.mail.MailSendException;
import org.springframework.mail.javamail.JavaMailSender;
import org.springframework.test.util.ReflectionTestUtils;
import tools.jackson.databind.json.JsonMapper;
class PortalPaymentMailServiceTest {
 private Aviso aviso(String evento,String correo) {
  return new Aviso(9L,1,evento,correo,"Cliente <Test>","VTA-TEST","PAG-TEST","Proyecto & Jardines","L-01","Cuotas N.º 2, 3",new BigDecimal("4395.80"),"PEN",LocalDate.of(2026,12,7),OffsetDateTime.parse("2026-12-07T14:00:00Z"),"Evidencia <ilegible>");
 }
 @Test void plantillaDistingueRecepcionConfirmacionYRechazo() throws Exception {
  var transport=new AppsScriptJavaMailSender(JsonMapper.builder().build(),"https://script.google.com/macros/s/test/exec","abcdefghijklmnopABCDEFGHIJKLMNOP0123456789abcdefghijkl");
  var sender=mock(JavaMailSender.class);
  when(sender.createMimeMessage()).thenAnswer(inv->transport.createMimeMessage());
  var email=new EmailService(sender);
  ReflectionTestUtils.setField(email,"remitente","gestion@example.test");
  ReflectionTestUtils.setField(email,"portalClienteUrl","https://portal.example.test/");
  for(String evento:new String[]{"RECIBIDO","CONFIRMADO","RECHAZADO"}){
   clearInvocations(sender);email.enviarAvisoPagoPortal(aviso(evento,"cliente@example.test"));
   var captor=ArgumentCaptor.forClass(MimeMessage.class);verify(sender).send(captor.capture());
   var payload=transport.payloadFor(captor.getValue());
   String html=payload.get("htmlBody").toString(),texto=payload.get("textBody").toString();
   assertTrue(html.contains("Cliente &lt;Test&gt;"));assertFalse(html.contains("Cliente <Test>"));
   assertTrue(html.contains("https://portal.example.test/portal/pagos"));
   if(evento.equals("RECIBIDO"))assertTrue(texto.contains("saldo aún no se ha reducido"));
   if(evento.equals("CONFIRMADO"))assertTrue(texto.contains("verificó y confirmó"));
   if(evento.equals("RECHAZADO"))assertTrue(html.contains("Evidencia &lt;ilegible&gt;"));
  }
 }
 @Test void ensayoSoloReservaDestinatarioExplicitoYRecuperaUnaVez(){
  var repo=mock(PortalPaymentMailRepository.class);var mail=mock(EmailService.class);
  var svc=new PortalPaymentMailService(repo,mail);
  ReflectionTestUtils.setField(svc,"destinatarioPrueba","cliente@example.test");
  ReflectionTestUtils.setField(svc,"codigoRecuperacion","PAG-CUO-2026-000039");
  when(repo.reservar("cliente@example.test")).thenReturn(Optional.empty());
  svc.enviarPendientes();svc.enviarPendientes();
  verify(repo,times(1)).recuperarOmitido("PAG-CUO-2026-000039","cliente@example.test");
  verify(repo,times(2)).reservar("cliente@example.test");
  verify(repo,never()).reservar();verifyNoInteractions(mail);
 }
 @Test void reintentaYOmiteSinDestinatario(){
  var repo=mock(PortalPaymentMailRepository.class);var mail=mock(EmailService.class);
  var a=aviso("RECIBIDO","cliente@example.test");var b=aviso("CONFIRMADO",null);
  when(repo.reservar()).thenReturn(Optional.of(a),Optional.of(b),Optional.empty());
  doThrow(new MailSendException("Fallo simulado")).when(mail).enviarAvisoPagoPortal(a);
  new PortalPaymentMailService(repo,mail).enviarPendientes();
  verify(repo).finalizar(a,"FALLO");verify(repo).finalizar(b,"OMITIDO");verify(mail,never()).enviarAvisoPagoPortal(b);
 }
}
