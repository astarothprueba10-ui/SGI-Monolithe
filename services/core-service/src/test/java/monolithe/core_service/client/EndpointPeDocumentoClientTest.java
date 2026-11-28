package monolithe.core_service.client;

import java.net.SocketTimeoutException;
import monolithe.core_service.exception.ConsultaIdentidadNoDisponibleException;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.params.ParameterizedTest;
import org.junit.jupiter.params.provider.ValueSource;
import org.springframework.http.HttpMethod;
import org.springframework.http.HttpStatus;
import org.springframework.http.MediaType;
import org.springframework.test.web.client.MockRestServiceServer;
import org.springframework.web.client.RestTemplate;
import tools.jackson.databind.json.JsonMapper;
import static org.junit.jupiter.api.Assertions.*;
import static org.springframework.test.web.client.match.MockRestRequestMatchers.*;
import static org.springframework.test.web.client.response.MockRestResponseCreators.*;

class EndpointPeDocumentoClientTest {
    private static final String URL_DNI = "https://api.endpoint.pe/v1/dni/00000001";
    private static final String URL_RUC = "https://api.endpoint.pe/v1/ruc/20000000001";
    private RestTemplate rest;
    private MockRestServiceServer server;
    private EndpointPeDocumentoClient client;

    @BeforeEach
    void preparar() {
        rest = new RestTemplate();
        server = MockRestServiceServer.bindTo(rest).build();
        client = new EndpointPeDocumentoClient(rest, JsonMapper.builder().build(), "clave-ficticia-de-prueba");
    }

    @Test
    void recuperaNombresSeparadosYEnviaElTokenSoloEnLaCabecera() {
        server.expect(requestTo(URL_DNI)).andExpect(method(HttpMethod.GET))
                .andExpect(header("Authorization", "Bearer clave-ficticia-de-prueba"))
                .andRespond(withSuccess("""
                        {"success":true,"data":{"dni":"00000001","nombres":"LUCÍA MARÍA",
                         "apellido_paterno":"PRUEBA","apellido_materno":"EJEMPLO","ruc":null}}
                        """, MediaType.APPLICATION_JSON));
        var persona = client.consultarDni("00000001").orElseThrow();
        assertEquals("Lucía María", persona.nombres());
        assertEquals("Prueba", persona.apellidoPaterno());
        assertEquals("Ejemplo", persona.apellidoMaterno());
        server.verify();
    }

    @Test
    void conservaIdentidadesConUnSoloApellido() {
        server.expect(requestTo(URL_DNI)).andRespond(withSuccess("""
                {"success":true,"data":{"dni":"00000001","nombres":"LUCÍA",
                 "apellido_paterno":null,"apellido_materno":"EJEMPLO"}}
                """, MediaType.APPLICATION_JSON));
        var persona = client.consultarDni("00000001").orElseThrow();
        assertEquals("Lucía", persona.nombres());
        assertEquals("Ejemplo", persona.apellidoMaterno());
        server.verify();
    }

    @Test
    void obtieneLaRazonSocialDelRucConSuGrafiaOriginal() {
        server.expect(requestTo(URL_RUC)).andExpect(method(HttpMethod.GET))
                .andExpect(header("Authorization", "Bearer clave-ficticia-de-prueba"))
                .andRespond(withSuccess("""
                        {"success":true,"data":{"ruc":"20000000001","razon_social":"EMPRESA DE PRUEBA S.A.C.",
                         "direccion":"Domicilio fiscal de prueba"}}
                        """, MediaType.APPLICATION_JSON));
        assertEquals("EMPRESA DE PRUEBA S.A.C.", client.consultarRazonSocial("20000000001").orElseThrow());
        server.verify();
    }

    @ParameterizedTest
    @ValueSource(strings = {"", "{", "null", "{}",
            "{\"success\":false,\"data\":{\"dni\":\"00000001\",\"nombres\":\"Lucía\"}}",
            "{\"success\":true,\"data\":{\"dni\":\"00000002\",\"nombres\":\"Lucía\"}}",
            "{\"success\":true,\"data\":{\"dni\":\"00000001\",\"nombres\":\"\"}}"})
    void rechazaUnaIdentidadInvalidaODeOtroDni(String body) {
        server.expect(requestTo(URL_DNI)).andRespond(withSuccess(body, MediaType.APPLICATION_JSON));
        assertThrows(ConsultaIdentidadNoDisponibleException.class, () -> client.consultarDni("00000001"));
        server.verify();
    }

    @Test
    void rechazaUnaRazonSocialAsociadaAOtroRuc() {
        server.expect(requestTo(URL_RUC)).andRespond(withSuccess("""
                {"success":true,"data":{"ruc":"20000000010","razon_social":"OTRA EMPRESA S.A.C."}}
                """, MediaType.APPLICATION_JSON));
        assertThrows(ConsultaIdentidadNoDisponibleException.class, () -> client.consultarRazonSocial("20000000001"));
        server.verify();
    }

    @ParameterizedTest
    @ValueSource(ints = {301, 401, 402, 403, 404, 429, 500, 502})
    void lasFallasExternasNoPublicanSusDetalles(int status) {
        server.expect(requestTo(URL_DNI)).andRespond(withStatus(HttpStatus.valueOf(status))
                .body("detalle privado del proveedor"));
        var error = assertThrows(ConsultaIdentidadNoDisponibleException.class, () -> client.consultarDni("00000001"));
        assertEquals("La consulta de identidad no está disponible.", error.getMessage());
        assertNull(error.getCause());
        server.verify();
    }

    @Test
    void un404DelPadronDevuelveDocumentoSinResultado() {
        server.expect(requestTo(URL_DNI)).andRespond(withStatus(HttpStatus.NOT_FOUND)
                .contentType(MediaType.APPLICATION_JSON).body("""
                        {"success":false,"error":"no_encontrado","data":null}
                        """));
        assertTrue(client.consultarDni("00000001").isEmpty());
        server.verify();
    }

    @Test
    void unTimeoutDejaDisponibleElRegistroManual() {
        server.expect(requestTo(URL_DNI)).andRespond(withException(new SocketTimeoutException("Tiempo agotado")));
        assertThrows(ConsultaIdentidadNoDisponibleException.class, () -> client.consultarDni("00000001"));
        server.verify();
    }

    @Test
    void noConsultaCuandoFaltaElTokenOMientrasElDocumentoEstaIncompleto() {
        var sinToken = new EndpointPeDocumentoClient(rest, JsonMapper.builder().build(), "");
        assertThrows(ConsultaIdentidadNoDisponibleException.class, () -> sinToken.consultarDni("00000001"));
        assertThrows(ConsultaIdentidadNoDisponibleException.class, () -> client.consultarRazonSocial("2000"));
        server.verify();
    }
}
