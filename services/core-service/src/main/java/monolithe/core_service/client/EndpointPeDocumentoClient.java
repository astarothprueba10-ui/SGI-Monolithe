package monolithe.core_service.client;

import lombok.extern.slf4j.Slf4j;
import monolithe.core_service.dto.DatosPersonaCrm;
import monolithe.core_service.exception.ConsultaIdentidadNoDisponibleException;
import org.springframework.http.HttpEntity;
import org.springframework.http.HttpHeaders;
import org.springframework.http.HttpMethod;
import org.springframework.http.MediaType;
import org.springframework.http.ResponseEntity;
import org.springframework.web.client.RestClientException;
import org.springframework.web.client.RestClientResponseException;
import org.springframework.web.client.RestTemplate;
import tools.jackson.core.JacksonException;
import tools.jackson.databind.JsonNode;
import tools.jackson.databind.json.JsonMapper;
import java.util.List;
import java.util.Optional;

/** Adaptador de los endpoints DNI y RUC de Endpoint.pe. */
@Slf4j
public class EndpointPeDocumentoClient implements ConsultaDocumentoClient {
    private static final String URL = "https://api.endpoint.pe/v1/{tipo}/{numero}";
    private final RestTemplate rest;
    private final JsonMapper mapper;
    private final String token;

    /** Recibe la clave del servidor y el cliente HTTP con tiempos de espera acotados. */
    public EndpointPeDocumentoClient(RestTemplate rest, JsonMapper mapper, String token) {
        this.rest = rest;
        this.mapper = mapper;
        this.token = token == null ? "" : token.strip();
    }

    /** Conserva los ceros iniciales y devuelve los nombres separados. */
    @Override
    public Optional<DatosPersonaCrm> consultarDni(String numero) {
        return consultar("dni", numero, 8).map(this::leerPersona);
    }

    /** Conserva la grafía de la razón social devuelta por el padrón. */
    @Override
    public Optional<String> consultarRazonSocial(String numero) {
        return consultar("ruc", numero, 11).map(data -> {
            String razonSocial = texto(data, "razon_social");
            if (razonSocial.isBlank()) throw noDisponible("ruc", "RESPUESTA_INVALIDA");
            return razonSocial;
        });
    }

    private Optional<JsonNode> consultar(String tipo, String numero, int longitud) {
        if (token.isBlank()) throw noDisponible(tipo, "TOKEN_AUSENTE");
        if (numero == null || !numero.matches("[0-9]{" + longitud + "}"))
            throw noDisponible(tipo, "DOCUMENTO_INVALIDO");
        var headers = new HttpHeaders();
        headers.setBearerAuth(token);
        headers.setAccept(List.of(MediaType.APPLICATION_JSON));
        try {
            var respuesta = rest.exchange(URL, HttpMethod.GET, new HttpEntity<>(headers), String.class, tipo, numero);
            return Optional.of(leerDatos(respuesta, tipo, numero));
        } catch (RestClientResponseException ex) {
            if (ex.getStatusCode().value() == 404 && esNoEncontrado(ex)) return Optional.empty();
            throw noDisponible(tipo, "HTTP_" + ex.getStatusCode().value());
        } catch (RestClientException ex) {
            throw noDisponible(tipo, "ERROR_DE_RED");
        } catch (JacksonException ex) {
            throw noDisponible(tipo, "RESPUESTA_INVALIDA");
        }
    }

    private JsonNode leerDatos(ResponseEntity<String> respuesta, String tipo, String numero) {
        if (!respuesta.getStatusCode().is2xxSuccessful())
            throw noDisponible(tipo, "HTTP_" + respuesta.getStatusCode().value());
        String body = respuesta.getBody();
        if (body == null || body.isBlank()) throw noDisponible(tipo, "RESPUESTA_INVALIDA");
        var raiz = mapper.readTree(body);
        var data = raiz.path("data");
        var exito = raiz.path("success");
        if (!exito.isBoolean() || !exito.asBoolean(false) || !numero.equals(texto(data, tipo)))
            throw noDisponible(tipo, "RESPUESTA_INVALIDA");
        return data;
    }

    private boolean esNoEncontrado(RestClientResponseException ex) {
        try {
            return "no_encontrado".equals(texto(mapper.readTree(ex.getResponseBodyAsString()), "error"));
        } catch (JacksonException invalidJson) {
            return false;
        }
    }

    private DatosPersonaCrm leerPersona(JsonNode data) {
        String nombres = texto(data, "nombres");
        String paterno = texto(data, "apellido_paterno");
        String materno = texto(data, "apellido_materno");
        if (nombres.isBlank() || nombres.length() > 120 || paterno.length() > 80 || materno.length() > 80)
            throw noDisponible("dni", "RESPUESTA_INVALIDA");
        return new DatosPersonaCrm(nombres, paterno, materno);
    }

    private String texto(JsonNode data, String campo) {
        var valor = data.path(campo);
        return valor.isString() ? valor.asString().strip() : "";
    }

    private ConsultaIdentidadNoDisponibleException noDisponible(String tipo, String motivo) {
        log.warn("CONSULTA_DOCUMENTO_NO_DISPONIBLE proveedor=endpoint.pe tipo={} motivo={}", tipo, motivo);
        return new ConsultaIdentidadNoDisponibleException();
    }
}
