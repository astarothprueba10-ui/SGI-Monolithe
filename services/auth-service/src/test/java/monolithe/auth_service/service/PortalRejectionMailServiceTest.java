package monolithe.auth_service.service;
import static org.junit.jupiter.api.Assertions.*;
import static org.mockito.Mockito.*;
import jakarta.mail.internet.MimeMessage;
import java.math.BigDecimal;
import java.time.LocalDate;
import java.util.Optional;
import monolithe.auth_service.repository.PortalRejectionMailRepository;
import monolithe.auth_service.repository.PortalRejectionMailRepository.Aviso;
import org.junit.jupiter.api.Test;
import org.mockito.ArgumentCaptor;
import org.springframework.mail.MailSendException;
import org.springframework.mail.javamail.JavaMailSender;
import org.springframework.test.util.ReflectionTestUtils;
import tools.jackson.databind.json.JsonMapper;
class PortalRejectionMailServiceTest {
 private Aviso aviso(String correo,int intento) {
  return new Aviso(99L,intento,correo,"Cliente de prueba","VTA-TEST","Proyecto & Jardines","L-01","Cuota N.º 2",new BigDecimal("2197.90"),"PEN",LocalDate.of(2026,12,4),"Comprobante <ilegible>","/portal/pagos?reintento=99");
 }
 @Test void plantillaEscapaContenidoYNoEnviaTransferenciaNueva() throws Exception {
  var transport=new AppsScriptJavaMailSender(JsonMapper.builder().build(),"https://script.google.com/macros/s/test/exec","abcdefghijklmnopABCDEFGHIJKLMNOP0123456789abcdefghijkl");
  var sender=mock(JavaMailSender.class);
  when(sender.createMimeMessage()).thenAnswer(inv->transport.createMimeMessage());
  var email=new EmailService(sender);
  ReflectionTestUtils.setField(email,"remitente","gestion@example.test");
  ReflectionTestUtils.setField(email,"portalClienteUrl","https://portal.example.test/");
  email.enviarRechazoComprobantePortal(aviso("cliente@example.test",1));
  var captor=ArgumentCaptor.forClass(MimeMessage.class);
  verify(sender).send(captor.capture());
  var payload=transport.payloadFor(captor.getValue());
  String html=payload.get("htmlBody").toString(),texto=payload.get("textBody").toString();
  assertTrue(html.contains("Comprobante &lt;ilegible&gt;"));
  assertFalse(html.contains("Comprobante <ilegible>"));
  assertTrue(html.contains("https://portal.example.test/portal/pagos?reintento=99"));
  assertTrue(texto.contains("no realices otra transferencia"));
 }
 @Test void reintentaFalloYOmiteSiNoHayCorreoAutorizado() {
  var repo=mock(PortalRejectionMailRepository.class);
  var mail=mock(EmailService.class);
  var a=aviso("cliente@example.test",1);var b=aviso(null,1);
  when(repo.reservar()).thenReturn(Optional.of(a),Optional.of(b),Optional.empty());
  doThrow(new MailSendException("Fallo simulado")).when(mail).enviarRechazoComprobantePortal(a);
  new PortalRejectionMailService(repo,mail).enviarPendientes();
  verify(repo).finalizar(a,"FALLO");
  verify(repo).finalizar(b,"OMITIDO");
  verify(mail,never()).enviarRechazoComprobantePortal(b);
 }
}
