package monolithe.cms_service.controller;

import monolithe.cms_service.config.PublicCaptureFilter;
import monolithe.cms_service.exception.GlobalExceptionHandler;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.http.MediaType;
import org.springframework.test.web.servlet.MockMvc;
import org.springframework.test.web.servlet.setup.MockMvcBuilders;
import java.util.UUID;

import static org.mockito.ArgumentMatchers.*;
import static org.mockito.Mockito.*;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.*;

class LeadPublicControllerTest {
    private JdbcTemplate jdbc;
    private MockMvc mvc;
    private static final String ID="00000000-0000-4000-8000-000000000001";

    @BeforeEach void setup(){
        jdbc=mock(JdbcTemplate.class);
        mvc=MockMvcBuilders.standaloneSetup(new LeadPublicController(jdbc))
            .setControllerAdvice(new GlobalExceptionHandler())
            .addFilters(new PublicCaptureFilter()).build();
    }
    private String body(String nombre,String telefono,boolean consent){
        return "{\"idSolicitud\":\""+ID+"\",\"nombre\":\""+nombre+"\",\"telefono\":\""+telefono+"\",\"autorizaContacto\":"+consent+"}";
    }
    @Test void registroMinimoNoRequiereCorreoDocumentoNiProyecto() throws Exception {
        when(jdbc.queryForObject(anyString(),eq(Boolean.class),any(Object[].class))).thenReturn(true);
        mvc.perform(post("/api/public/leads").contentType(MediaType.APPLICATION_JSON)
            .content(body("María","987654321",true)))
            .andExpect(status().isCreated())
            .andExpect(jsonPath("$.recibido").value(true))
            .andExpect(jsonPath("$.idPersona").doesNotExist())
            .andExpect(jsonPath("$.telefono").doesNotExist());
        verify(jdbc).queryForObject(contains("CAST(? AS uuid)"),eq(Boolean.class),
            eq(UUID.fromString(ID)),eq("María"),eq("987654321"),isNull(),eq(true),
            isNull(),isNull(),isNull(),isNull(),isNull());
    }
    @Test void rechazaEntradaMaliciosaAntesDeConsultarSql() throws Exception {
        mvc.perform(post("/api/public/leads").contentType(MediaType.APPLICATION_JSON)
            .content(body("Nombre' OR '1'='1","987654321",true))).andExpect(status().isBadRequest());
        mvc.perform(post("/api/public/leads").contentType(MediaType.APPLICATION_JSON)
            .content(body("<script>","987654321",true))).andExpect(status().isBadRequest());
        mvc.perform(post("/api/public/leads").contentType(MediaType.APPLICATION_JSON)
            .content(body("María","98765432X",true))).andExpect(status().isBadRequest());
        mvc.perform(post("/api/public/leads").contentType(MediaType.APPLICATION_JSON)
            .content(body("María","987654321",false))).andExpect(status().isBadRequest());
        verifyNoInteractions(jdbc);
    }
    @Test void limitaCuerpoAntesDeDeserializar() throws Exception {
        mvc.perform(post("/api/public/leads").contentType(MediaType.APPLICATION_JSON)
            .content(body("A".repeat(9000),"987654321",true))).andExpect(status().isPayloadTooLarge());
        verifyNoInteractions(jdbc);
    }
}
