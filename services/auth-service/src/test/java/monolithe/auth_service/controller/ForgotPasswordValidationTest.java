package monolithe.auth_service.controller;

import monolithe.auth_service.exception.GlobalExceptionHandler;
import monolithe.auth_service.service.AuditService;
import monolithe.auth_service.service.AuthenticationService;
import monolithe.auth_service.service.MfaInvitationService;
import monolithe.auth_service.service.PasswordResetService;
import monolithe.auth_service.repository.projection.RecoveryRequestResult;
import java.util.Optional;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.params.ParameterizedTest;
import org.junit.jupiter.params.provider.ValueSource;
import org.springframework.http.MediaType;
import org.springframework.test.web.servlet.MockMvc;
import org.springframework.test.web.servlet.setup.MockMvcBuilders;

import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.anyString;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.never;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.jsonPath;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.status;

class ForgotPasswordValidationTest {

    private MockMvc mockMvc;
    private PasswordResetService passwordResetService;

    @BeforeEach
    void setUp() {
        AuthenticationService authenticationService = mock(AuthenticationService.class);
        passwordResetService = mock(PasswordResetService.class);
        AuditService auditService = mock(AuditService.class);

        AuthController authController = new AuthController(
                authenticationService,
                mock(MfaInvitationService.class),
                passwordResetService,
                auditService
        );

        mockMvc = MockMvcBuilders.standaloneSetup(authController)
                .setControllerAdvice(new GlobalExceptionHandler())
                .build();
    }

    @Test
    void debeAceptarOrigenBACKOFFICE() throws Exception {
        mockMvc.perform(post("/api/auth/forgot-password")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("{\"usuario\":\"12345678\",\"origen\":\"BACKOFFICE\"}"))
                .andExpect(status().isOk());
    }

    @Test
    void debeAceptarOrigenPORTAL_CLIENTE() throws Exception {
        mockMvc.perform(post("/api/auth/forgot-password")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("{\"usuario\":\"cliente\",\"origen\":\"PORTAL_CLIENTE\"}"))
                .andExpect(status().isOk());
    }

    @ParameterizedTest
    @ValueSource(strings = {"ADMIN", "portal_cliente", "backoffice", "WEB", "", "  "})
    void debeRechazarOrigenInvalido(String origen) throws Exception {
        String body = "{\"usuario\":\"admin\",\"origen\":\"" + origen + "\"}";
        mockMvc.perform(post("/api/auth/forgot-password")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(body))
                .andExpect(status().isBadRequest());

        verify(passwordResetService, never())
                .solicitarRecuperacion(anyString(), anyString(), anyString(), anyString());
    }

    @Test
    void debeRechazarOrigenAusente() throws Exception {
        mockMvc.perform(post("/api/auth/forgot-password")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("{\"usuario\":\"admin\"}"))
                .andExpect(status().isBadRequest());
    }

    @Test
    void debeRechazarUsuarioAusente() throws Exception {
        mockMvc.perform(post("/api/auth/forgot-password")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("{\"origen\":\"BACKOFFICE\"}"))
                .andExpect(status().isBadRequest());
    }

    @Test
    void debeRechazarUsuarioConCaracteresInvalidos() throws Exception {
        mockMvc.perform(post("/api/auth/forgot-password")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("{\"usuario\":\"<script>alert(1)</script>\",\"origen\":\"BACKOFFICE\"}"))
                .andExpect(status().isBadRequest());
    }

    @Test
    void debeRechazarUsuarioConMasDe120Caracteres() throws Exception {
        String usuarioLargo = "a".repeat(121);
        mockMvc.perform(post("/api/auth/forgot-password")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("{\"usuario\":\"" + usuarioLargo + "\",\"origen\":\"BACKOFFICE\"}"))
                .andExpect(status().isBadRequest());
    }

    @Test
    void debeInformarFalloDeEnvioBackofficeCuandoSmtpFalla() throws Exception {
        org.springframework.mail.MailSendException smtpError =
                new org.springframework.mail.MailSendException("SMTP caido");

        org.mockito.Mockito.doThrow(smtpError)
                .when(passwordResetService)
                .solicitarRecuperacion(anyString(), anyString(), any(), any());

        mockMvc.perform(post("/api/auth/forgot-password")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("{\"usuario\":\"12345678\",\"origen\":\"BACKOFFICE\"}"))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.enviado").value(false))
                .andExpect(jsonPath("$.mensaje").value("No pudimos enviar el correo de recuperación. Inténtalo más tarde."));
    }

    @ParameterizedTest
    @ValueSource(strings = {"admin", "1234567", "123456789", "1234' OR '1'='1", "a..b@example.com", "a@-example.com", "a@example", "a@example..com"})
    void debeRechazarIdentificadorBackofficeInvalido(String usuario) throws Exception {
        mockMvc.perform(post("/api/auth/forgot-password")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("{\"usuario\":\"" + usuario + "\",\"origen\":\"BACKOFFICE\"}"))
                .andExpect(status().isBadRequest());
        verify(passwordResetService, never()).solicitarRecuperacion(any(), any(), any(), any());
    }

    @ParameterizedTest
    @ValueSource(strings = {
        "{\"usuario\":\"12345678\",\"origen\":\"BACKOFFICE\",\"tipoIdentificador\":\"DNI\"}",
        "{\"usuario\":\"123456789\",\"origen\":\"BACKOFFICE\",\"tipoIdentificador\":\"CE\"}",
        "{\"usuario\":\"123456789012\",\"origen\":\"BACKOFFICE\",\"tipoIdentificador\":\"CE\"}"
    })
    void debeAceptarFormatosDniYCe(String body) throws Exception {
        mockMvc.perform(post("/api/auth/forgot-password")
                        .contentType(MediaType.APPLICATION_JSON).content(body))
                .andExpect(status().isOk()).andExpect(jsonPath("$.enviado").value(false));
        verify(passwordResetService).solicitarRecuperacion(any(), any(), any(), any());
    }

    @Test
    void debeRechazarTipoDocumentoQueNoCoincide() throws Exception {
        mockMvc.perform(post("/api/auth/forgot-password")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("{\"usuario\":\"persona@example.com\",\"origen\":\"BACKOFFICE\",\"tipoIdentificador\":\"DNI\"}"))
                .andExpect(status().isBadRequest());
        verify(passwordResetService, never()).solicitarRecuperacion(any(), any(), any(), any());
    }

    @Test
    void soloConfirmaCuandoElServicioEnviaCorreoYEnmascaraDireccion() throws Exception {
        when(passwordResetService.solicitarRecuperacion(any(), any(), any(), any()))
                .thenReturn(Optional.of(new RecoveryRequestResult(1L, "persona@example.com")));
        mockMvc.perform(post("/api/auth/forgot-password")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("{\"usuario\":\"12345678\",\"origen\":\"BACKOFFICE\",\"tipoIdentificador\":\"DNI\"}"))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.enviado").value(true))
                .andExpect(jsonPath("$.correoEnmascarado").value("pe****@example.com"));
    }

    @ParameterizedTest
    @ValueSource(strings = {
        "{\"usuario\":\"AB123456\",\"origen\":\"BACKOFFICE\",\"tipoIdentificador\":\"CE\"}",
        "{\"usuario\":\"1234567\",\"origen\":\"BACKOFFICE\",\"tipoIdentificador\":\"CE\"}",
        "{\"usuario\":\"1234567890123\",\"origen\":\"BACKOFFICE\",\"tipoIdentificador\":\"CE\"}",
        "{\"usuario\":\"AB1234\",\"origen\":\"BACKOFFICE\",\"tipoIdentificador\":\"PASAPORTE\"}",
        "{\"usuario\":\"12345678901\",\"origen\":\"BACKOFFICE\",\"tipoIdentificador\":\"RUC\"}",
        "{\"usuario\":\"persona@example.com\",\"origen\":\"BACKOFFICE\",\"tipoIdentificador\":\"CORREO\"}"
    })
    void debeRechazarTiposYFormatosNoPermitidosBackoffice(String body) throws Exception {
        mockMvc.perform(post("/api/auth/forgot-password")
                        .contentType(MediaType.APPLICATION_JSON).content(body))
                .andExpect(status().isBadRequest());
        verify(passwordResetService, never()).solicitarRecuperacion(any(), any(), any(), any());
    }
}
