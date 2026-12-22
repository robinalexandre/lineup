import Foundation
import HubCore
import HubFixtures
import Testing

@testable import HubAPI

@Suite("Bank accounts (§41)")
struct BankingTests {
    @Test("The page decodes: connections, balances or none, the consent's days, the alerts")
    func page() throws {
        let page = try Fixtures.decode(BankingPage.self, from: "banking")
        #expect(page.provider == "enable_banking" && page.consentDays == 90 && page.lastSync != nil)
        #expect(page.connections.count == 3 && page.alerts.count == 2)
        #expect(page.connections.map(\.space) == [.perso, .perso, .pro] && page.connections.map(\.psuType) == ["personal", nil, "business"])
        let ca = page.connections[0]
        #expect(ca.bank == "Crédit Agricole Normandie" && ca.status == .authorized && ca.daysLeft == 89 && !ca.expiringSoon && ca.isAuthorized)
        #expect(ca.accounts[0].balance?.readAt != nil)
        #expect(ca.accounts.map(\.ibanTail) == ["0123", "0456"])
        #expect(ca.accounts[0].balance?.amount == 2314.27 && ca.accounts[0].balance?.currency == "EUR" && ca.accounts[0].balance?.kind == "booked")
        let bourso = page.connections[1]
        #expect(bourso.expiringSoon && bourso.daysLeft == 5 && bourso.accounts[0].balance == nil)
        #expect(page.alerts[0].kind == .balanceBelow && page.alerts[0].amount == 500 && page.alerts[0].currency == "EUR" && page.alerts[0].account == "Compte courant" && page.alerts[0].fired == 1)
        #expect(page.alerts[1].kind == .incomingTransfer && page.alerts[1].amount == nil && page.alerts[1].match == "salaire" && page.alerts[1].lastFired == nil)
    }

    @Test("A value from a later hub reads as unknown, never as a failure")
    func lenient() throws {
        let json = """
            {"provider": "other", "connections": [{"id": "bank_1", "bank": "X", "country": "FR", "status": "frozen",
             "accounts": [{"id": "a", "name": "A", "balance": {"amount": 1, "currency": "EUR", "kind": "odd", "at": "not a date"}}, {"name": "no id"}]}, 3],
             "alerts": [{"id": "ba_1", "kind": "weather", "amount": "many"}], "last_sync": null}
            """
        let page = try HubJSON.decode(BankingPage.self, from: Data(json.utf8))
        #expect(page.connections.count == 1 && page.connections[0].status == .unknown && !page.connections[0].isAuthorized)
        #expect(page.connections[0].accounts.count == 1 && page.connections[0].accounts[0].balance?.at == nil)
        #expect(page.alerts[0].kind == .unknown && page.alerts[0].amount == nil && page.consentDays == 90)
        let flow = try HubJSON.decode(BankFlowResponse.self, from: Data(#"{"flow": {"id": "bf_1", "status": "paused"}}"#.utf8)).flow
        #expect(flow.status == .unknown && flow.status.isOver && flow.authorizeURL == nil)
    }

    @Test("Routes, and the callback the session waits on")
    func routes() throws {
        #expect(Routes.Banking.page().routeDescription == "GET /banking")
        let banks = Routes.Banking.banks(country: "FR", query: "crédit")
        #expect(banks.routeDescription == "GET /banking/banks" && query(banks)["country"] == "FR" && query(banks)["q"] == "crédit")
        let connect = Routes.Banking.connect(BankConnectStart(bank: "Qonto", country: "FR", psuType: "business", renews: "bank_1"))
        #expect(connect.routeDescription == "POST /banking/connections")
        #expect(
            bodyObject(connect.body) as NSDictionary
                == ["bank": "Qonto", "country": "FR", "psu_type": "business", "renews": "bank_1", "return_to": "app"] as NSDictionary)
        #expect(Routes.Banking.flow("bf_1").routeDescription == "GET /banking/flows/bf_1")
        #expect(Routes.Banking.cancelFlow("bf_1").routeDescription == "DELETE /banking/flows/bf_1")
        #expect(Routes.Banking.refresh("bank_1").routeDescription == "POST /banking/connections/bank_1/refresh")
        #expect(Routes.Banking.disconnect("bank_1").routeDescription == "DELETE /banking/connections/bank_1")
        #expect(Routes.Banking.removeAlert("ba_1").routeDescription == "DELETE /banking/alerts/ba_1")
        #expect(HubFeature(rootPath: "/banking") == .banking)

        #expect(BankConsent.callbackHost(pairedHost: "Hub.Example.com:8443") == "hub.example.com")
        let back = URL(string: "https://hub.example.com/lineup/settings/banking?flow=bf_12")!
        #expect(try BankConsent.flowID(from: back, host: "hub.example.com") == "bf_12")
        #expect(throws: BankConsent.CallbackError.wrongAddress) {
            try BankConsent.flowID(from: URL(string: "https://evil.example/lineup/settings/banking?flow=bf_12")!, host: "hub.example.com")
        }
        #expect(throws: BankConsent.CallbackError.noFlow) {
            try BankConsent.flowID(from: URL(string: "https://hub.example.com/lineup/settings/banking")!, host: "hub.example.com")
        }

        #expect(BankConsent.appScheme == "hub")
        #expect(try BankConsent.flowID(fromApp: URL(string: "hub://banking/consent?flow=bf_12")!) == "bf_12")
        #expect(throws: BankConsent.CallbackError.wrongAddress) {
            try BankConsent.flowID(fromApp: URL(string: "hub://pr/consent?flow=bf_12")!)
        }
        #expect(throws: BankConsent.CallbackError.noFlow) {
            try BankConsent.flowID(fromApp: URL(string: "hub://banking/consent")!)
        }
    }

    @Test("The demo searches its banks, gives a consent by the second read, refreshes, disconnects and removes an alert")
    func mock() async throws {
        let client = fixedMock()
        let page = try await client.send(Routes.Banking.page())
        #expect(page.connections.count == 3 && page.alerts.count == 2)
        let banks = try await client.send(Routes.Banking.banks(country: "fr", query: "credit")).banks
        #expect(banks.map(\.name) == ["Crédit Agricole Normandie"] && banks[0].asksCustomerKind)
        let flow = try await client.send(Routes.Banking.connect(BankConnectStart(bank: "Qonto", country: "FR", psuType: "business"))).flow
        #expect(flow.status == .waiting && flow.authorizeURL != nil)
        let first = try await client.send(Routes.Banking.flow(flow.id)).flow
        #expect(first.status == .waiting)
        let second = try await client.send(Routes.Banking.flow(flow.id)).flow
        #expect(second.status == .done && second.connection?.bank == "Qonto" && second.connection?.accounts.first?.ibanTail == "4567")
        #expect(second.connection?.space == .pro)
        let refreshed = try await client.send(Routes.Banking.refresh("bank_1a2b3c4d")).connection
        #expect(refreshed.accounts.first?.balance?.at != nil)
        _ = try await client.send(Routes.Banking.disconnect("bank_5e6f7a8b"))
        _ = try await client.send(Routes.Banking.removeAlert("ba_0a1b2c3d"))
        let after = try await client.send(Routes.Banking.page())
        #expect(after.connections.map(\.bank) == ["Crédit Agricole Normandie", "Société Générale", "Qonto"] && after.alerts.map(\.id) == ["ba_4e5f6a7b"])
    }

    @Test("An account's movements decode, newest first, signed by direction, the pending ones marked")
    func transactions() throws {
        let page = try Fixtures.decode(BankTransactionsPage.self, from: "banking-transactions")
        #expect(page.accountID == "acct_9f8e7d6c" && page.readAt != nil && page.transactions.count == 5)
        let first = page.transactions[0]
        #expect(first.status == .pending && first.direction == .out && first.signedAmount == -9.99 && first.counterparty == nil)
        #expect(page.transactions[1].direction == .in && page.transactions[1].signedAmount == 2450 && page.transactions[1].date == "2026-11-25")

        let odd = try HubJSON.decode(BankTransactionsPage.self, from: Data(#"""
            {"account_id": "a", "transactions": [{"id": "t", "direction": "sideways", "status": "held", "amount": "x"}, {"no": "id"}]}
            """#.utf8))
        #expect(odd.transactions.count == 1 && odd.transactions[0].direction == .out && odd.transactions[0].status == .booked && odd.transactions[0].amount == 0)
        let route = Routes.Banking.transactions(accountID: "acct_1", days: 30)
        #expect(route.routeDescription == "GET /banking/accounts/acct_1/transactions" && query(route)["days"] == "30")
    }

    @Test("Qonto decodes: organisations with accounts, unpaid invoices and drafts, an organisation that failed")
    func qonto() throws {
        let page = try Fixtures.decode(QontoPage.self, from: "qonto")
        #expect(page.organisations.count == 2 && page.readAt != nil)
        let studio = page.organisations[0]
        #expect(studio.title == "Studio Robin" && studio.error == nil && studio.accounts.map(\.ibanTail) == ["2718", "1618"])
        #expect(studio.unpaidInvoices.map(\.overdue) == [true, false] && studio.unpaidInvoices[0].dueOn == "2026-11-19")
        #expect(studio.draftInvoices.count == 1 && studio.draftInvoices[0].number == nil)
        #expect(page.organisations[1].title == "holding" && page.organisations[1].error != nil)
        #expect(Routes.Qonto.page().routeDescription == "GET /qonto" && HubFeature(rootPath: "/qonto") == .qonto)
    }

    @Test("The demo reads an account's movements and Qonto; an unknown account is not found")
    func activityMock() async throws {
        let client = fixedMock()
        let movements = try await client.send(Routes.Banking.transactions(accountID: "acct_7a6b5c4d"))
        #expect(movements.accountID == "acct_7a6b5c4d" && movements.transactions.count == 5)
        await #expect(throws: APIError.self) { try await client.send(Routes.Banking.transactions(accountID: "nope")) }
        await #expect(throws: APIError.self) { try await client.send(Routes.Banking.transactions(accountID: "acct_7a6b5c4d", days: 91)) }
        let qonto = try await client.send(Routes.Qonto.page())
        #expect(qonto.organisations.first?.unpaidInvoices.count == 2)
        let movements2 = try await client.send(Routes.Qonto.transactions(organisation: "studio", accountID: "qa_main"))
        #expect(movements2.accountID == "qa_main" && movements2.transactions.count == 5)
        let draft = try await client.send(Routes.Qonto.invoice(organisation: "studio", id: "qi_3")).invoice
        #expect(draft.invoice.status == "draft" && !draft.hasPDF && draft.items.count == 1)
        await #expect(throws: APIError.self) { try await client.send(Routes.Qonto.invoice(organisation: "nope", id: "qi_3")) }
    }

    @Test("An invoice decodes in full, a draft with its lines and totals; its routes")
    func qontoInvoice() throws {
        let detail = try Fixtures.decode(QontoInvoiceResponse.self, from: "qonto-invoice").invoice
        #expect(detail.invoice.client == "Café Lumière" && !detail.hasPDF && detail.net == 350 && detail.vatAmount == 70)
        #expect(detail.items == [QontoInvoiceItem(title: "Carte et affiches", description: "Mise en page, deux formats", quantity: 2, unitPrice: 175, vatRate: 0.2, subtotal: 350)])
        #expect(Routes.Qonto.invoicePDF(organisation: "studio", id: "i1").routeDescription == "GET /qonto/studio/invoices/i1/pdf")
        #expect(Routes.Qonto.transactions(organisation: "studio", accountID: "a").routeDescription == "GET /qonto/studio/accounts/a/transactions")
    }

    @Test("The setup decodes: the certificate to upload, the redirect URL, the application checked")
    func setup() throws {
        let setup = try Fixtures.decode(BankingSetupAnswer.self, from: "banking-setup").setup
        #expect(setup.available && setup.keySet && setup.storeKeySet && setup.hasKeys && !setup.running && setup.appID == nil)
        #expect(setup.consoleURL?.absoluteString == "https://enablebanking.com/cp/applications")
        #expect(setup.redirectURL == "https://hub.example.com/v1/banking/callback")
        #expect(setup.certificate?.hasPrefix("-----BEGIN CERTIFICATE-----") == true)
        let checked = try Fixtures.decode(BankingSetupChecked.self, from: "banking-setup-checked")
        #expect(checked.setup.appID == "5f0c6a8e-2b1d-4c3e-9f7a-1b2c3d4e5f60" && checked.setup.redirectURL == nil)
        #expect(checked.application.name == "Lineup at home" && !checked.application.isSandbox)
        #expect(!checked.application.active && !checked.application.redirectOK)

        let bare = try HubJSON.decode(BankingSetupChecked.self, from: Data(#"""
            {"setup": {"key_set": false, "certificate": "", "console_url": null},
             "application": {"name": null, "environment": null, "active": true, "redirect_ok": true}}
            """#.utf8))
        #expect(!bare.setup.hasKeys && bare.setup.certificate == nil && bare.setup.consoleURL == nil && bare.setup.available)
        #expect(bare.application.name.isEmpty && bare.application.environment.isEmpty && bare.application.active)
    }

    @Test("Setup routes, in the app's language so the refusals come in it")
    func setupRoutes() throws {
        #expect(Routes.Banking.setup().routeDescription == "GET /features/banking/setup")
        #expect(Routes.Banking.makeKeys().routeDescription == "POST /features/banking/setup/keys")
        let check = Routes.Banking.checkApplication("5F0C6A8E-2B1D-4C3E-9F7A-1B2C3D4E5F60")
        #expect(check.routeDescription == "PUT /features/banking/setup")
        #expect(bodyObject(check.body) as NSDictionary == ["app_id": "5F0C6A8E-2B1D-4C3E-9F7A-1B2C3D4E5F60"] as NSDictionary)
        #expect(query(check)["lang"] == HubLanguage.code && query(Routes.Banking.setup())["lang"] == HubLanguage.code)
    }

    @Test("The demo makes the keys, refuses a bad ID, keeps a good one, then runs once on and restarted")
    func setupMock() async throws {
        let client = fixedMock()
        let first = try await client.send(Routes.Banking.setup()).setup
        #expect(!first.keySet && first.certificate == nil && first.redirectURL != nil && !first.running)
        await #expect(throws: APIError.self) { try await client.send(Routes.Banking.checkApplication("5f0c6a8e-2b1d-4c3e-9f7a-1b2c3d4e5f60")) }
        let keys = try await client.send(Routes.Banking.makeKeys()).setup
        #expect(keys.hasKeys)
        let again = try await client.send(Routes.Banking.makeKeys()).setup
        #expect(again.certificate == keys.certificate)

        do {
            _ = try await client.send(Routes.Banking.checkApplication("not an id"))
            Issue.record("a bad ID was kept")
        } catch {
            guard case .invalid(let field, _) = error else { Issue.record("\(error)"); return }
            #expect(field == "app_id")
        }
        do {
            _ = try await client.send(Routes.Banking.checkApplication("00000000-0000-0000-0000-000000000000"))
            Issue.record("a rejected ID was kept")
        } catch {
            guard case .server(422, "app_rejected"?, let detail?) = error else { Issue.record("\(error)"); return }
            #expect(!detail.isEmpty)
        }
        let waiting = try await client.send(Routes.Banking.checkApplication("11111111-2b1d-4c3e-9f7a-1b2c3d4e5f60"))
        #expect(!waiting.application.active && waiting.application.redirectOK)
        let checked = try await client.send(Routes.Banking.checkApplication(" 5F0C6A8E-2B1D-4C3E-9F7A-1B2C3D4E5F60 "))
        #expect(checked.application.active && checked.setup.appID == "5f0c6a8e-2b1d-4c3e-9f7a-1b2c3d4e5f60" && !checked.setup.running)

        let on = try await client.send(Routes.Features.turn("banking", on: true)).feature
        #expect(on.on && on.restartNeeded)
        _ = try await client.send(Routes.Features.restart())
        #expect(try await client.send(Routes.Banking.setup()).setup.running)
    }
}
