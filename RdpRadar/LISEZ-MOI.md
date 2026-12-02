# RDP Radar

Application portable Windows 11, PowerShell 7 et WPF. Aucune installation ni élévation requise ; le dossier doit être accessible en écriture.

## Lancement

Double-cliquez sur **RDP Radar.lnk** dans ce dossier. Gardez Scanner.cs, MainWindow.xaml et RdpRadar.ps1 ensemble.
Si vous déplacez le dossier, le raccourci devra être recréé. Vous pouvez toujours lancer depuis PowerShell 7 :

```powershell
pwsh -NoProfile -STA -File '.\RdpRadar.ps1'
```

## Utilisation

1. Vérifiez le réseau proposé, par exemple `192.168.1.0/24`, et le port `3389`.
2. Cliquez sur **Scanner le réseau**. La fenêtre reste utilisable et **Arrêter** annule le scan.
3. Recherchez un nom ou une IP. Sélectionnez un poste puis **Ajouter / retirer favori** pour le conserver.
4. Double-cliquez sur une ligne ou cliquez sur **Se connecter**. Windows vous demande les identifiants nécessaires.
5. **Ajouter une IP** conserve manuellement un poste, même s'il n'a pas été détecté.

Le scan vérifie le port TCP sans nécessiter de réponse au ping. **Port TCP ouvert** indique un service potentiel, pas une authentification RDP réussie ni une validation du protocole RDP. Un serveur TCP différent peut écouter sur ce port. **Non détecté** signifie absence de connexion TCP pendant le scan ; le poste peut être éteint, filtré ou trop lent.

Les noms sont obtenus par DNS inverse quand disponible. À défaut, l'IP est affichée. Les noms DNS peuvent différer des noms Windows. Les délais de connexion sont de 600 ms et de résolution DNS de 500 ms, avec 64 sondes simultanées.

Plages IPv4 prises en charge : `/20` à `/32`, soit au maximum 4094 adresses. Pour un réseau plus large, scannez plusieurs sous-réseaux. La détection initiale utilise le premier adaptateur avec une passerelle IPv4 ; si son préfixe est inférieur à /20, seule une plage /20 contenant l'adresse locale est proposée. Vérifiez la plage en présence de VPN ou de plusieurs cartes réseau.

Pour recevoir une connexion, le PC cible doit prendre en charge l'hébergement RDP, avoir Bureau à distance activé et autoriser votre compte et le trafic réseau correspondant. L'application ne modifie aucun pare-feu ni paramètre Windows.

## Données et diagnostic

Les favoris et la dernière plage sont sauvegardés dans `data\settings.json`, à côté de l'application. Aucun mot de passe n'est stocké par RDP Radar. Les éventuels identifiants mémorisés relèvent du client Windows.

Les journaux permanents sont dans `data\logs` : scans, erreurs, commandes mstsc, PID et codes de sortie lorsque le client se termine pendant que Radar reste ouvert. StdOut/StdErr sont également redirigés ; ces fichiers peuvent rester vides pour un client graphique. Fermer Radar laisse les sessions RDP ouvertes. Une instance par dossier est autorisée.

L'application respecte la stratégie d'exécution PowerShell de votre machine. Elle ne la modifie pas et ne la contourne pas.
