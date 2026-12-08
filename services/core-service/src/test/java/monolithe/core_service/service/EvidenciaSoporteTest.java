package monolithe.core_service.service;
import org.junit.jupiter.api.Test;
import org.springframework.web.server.ResponseStatusException;
import static org.junit.jupiter.api.Assertions.*;
class EvidenciaSoporteTest {
 @Test void permiteAusenciaYUnaImagenReal() throws Exception {
  PortalClienteService.validarEvidenciaSoporte(null);
  var imagen=new java.awt.image.BufferedImage(20,20,java.awt.image.BufferedImage.TYPE_INT_RGB);
  var bytes=new java.io.ByteArrayOutputStream();
  javax.imageio.ImageIO.write(imagen,"png",bytes);
  String b64=java.util.Base64.getEncoder().encodeToString(bytes.toByteArray());
  assertDoesNotThrow(()->PortalClienteService.validarEvidenciaSoporte("data:image/png;base64,"+b64));
  assertThrows(ResponseStatusException.class,()->PortalClienteService.validarEvidenciaSoporte("data:image/jpeg;base64,"+b64));
  assertThrows(ResponseStatusException.class,()->PortalClienteService.validarEvidenciaSoporte("data:image/png;base64,AAAA"));
  assertThrows(ResponseStatusException.class,()->PortalClienteService.validarEvidenciaSoporte("data:image/svg+xml;base64,AAAA"));
 }
}
