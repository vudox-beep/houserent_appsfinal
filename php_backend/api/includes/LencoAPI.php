<?php 
class LencoAPI { 
    private $baseUrl; 
    private $apiKey; 

    public function __construct() { 
        $configuredUrl = defined('LENCO_BASE_URL') ? LENCO_BASE_URL : (getenv('LENCO_BASE_URL') ?: 'https://api.lenco.co/access/v2');
        $configuredKey = defined('LENCO_KEY') ? LENCO_KEY : (getenv('LENCO_KEY') ?: '');
        $this->baseUrl = rtrim(str_replace('`', '', (string)$configuredUrl), '/');
        $this->apiKey = (string)$configuredKey;
    } 

    private function getAuthorizationHeader() { 
        $key = (string) $this->apiKey; 
        $normalized = strtolower($key); 

        if ($key !== '' && strpos($normalized, 'bearer ') !== 0) { 
            return 'Bearer ' . $key; 
        } 

        return $key; 
    } 

    private function request($method, $endpoint, $data = []) { 
        $url = $this->baseUrl . $endpoint; 
        $ch = curl_init(); 
        
        $headers = [ 
            'Authorization: ' . $this->getAuthorizationHeader(), 
            'Content-Type: application/json', 
            'Accept: application/json',
            'User-Agent: HouseRentAfrica-Backend/1.0'
        ]; 

        curl_setopt($ch, CURLOPT_URL, $url); 
        curl_setopt($ch, CURLOPT_RETURNTRANSFER, true); 
        curl_setopt($ch, CURLOPT_HTTPHEADER, $headers); 
        curl_setopt($ch, CURLOPT_USERAGENT, 'HouseRentAfrica-Backend/1.0');
        curl_setopt($ch, CURLOPT_IPRESOLVE, CURL_IPRESOLVE_V4);
        curl_setopt($ch, CURLOPT_SSL_VERIFYPEER, true);
        curl_setopt($ch, CURLOPT_SSL_VERIFYHOST, 2);
        curl_setopt($ch, CURLOPT_TIMEOUT, 45); 

        if ($method === 'POST') { 
            curl_setopt($ch, CURLOPT_POST, 1); 
            curl_setopt($ch, CURLOPT_POSTFIELDS, json_encode($data)); 
        } 

        $response = curl_exec($ch); 
        $error = curl_error($ch); 
        curl_close($ch); 

        if ($error) { 
            return ['status' => false, 'message' => $error]; 
        } 

        return json_decode($response, true); 
    } 

    public function normalizePhone($phone, $countryIso = 'zm') { 
        $digits = preg_replace('/\D+/', '', $phone); 
        
        // Extended African country codes 
        $codes = [ 
            'zm' => '260', 
            'mw' => '265', 
            'ke' => '254', 
            'ug' => '256', 
            'tz' => '255', 
            'rw' => '250', 
            'gh' => '233', 
            'ng' => '234', 
            'za' => '27', 
            'zw' => '263', 
            'bw' => '267', 
            'mz' => '258', 
            'ls' => '266', 
            'sz' => '266', 
            'na' => '264', 
            'ao' => '244', 
            'cd' => '243' 
        ]; 

        $countryCode = $codes[strtolower($countryIso)] ?? '260'; 

        // If number starts with country code, strip it 
        if (strpos($digits, $countryCode) === 0) { 
            $digits = substr($digits, strlen($countryCode)); 
        } 

        // Strip leading zero 
        if (strpos($digits, '0') === 0) { 
            $digits = ltrim($digits, '0'); 
        } 

        return $digits; 
    } 

    public function initiateMobileMoney($amount, $currency, $phone, $operator, $country = 'zm', $reference = null) {
        $normalizedPhone = $this->normalizePhone($phone, $country); 
        $collectionReference = $reference ?: ('SUB-' . uniqid() . '-' . time());
        
        // Correct payload structure for Lenco Mobile Money 
        $payload = [ 
            'amount' => number_format((float) $amount, 2, '.', ''), 
            'currency' => $currency, 
            'reference' => $collectionReference,
            'type' => 'mobile-money', 
            'mobileMoneyDetails' => [ 
                'country' => strtoupper($country), // ZM or MW 
                'phone' => $normalizedPhone, 
                'operator' => strtolower($operator), 
            ], 
            'bearer' => 'customer', 
        ]; 

        $response = $this->request('POST', '/collections/mobile-money', $payload); 
        
        // If response doesn't have reference but was successful, add our generated reference for tracking 
        if (isset($response['status']) && $response['status'] === true && !isset($response['data']['reference'])) { 
            $response['data']['reference'] = $payload['reference']; 
        } 
        
        return $response; 
    } 

    public function verifyTransaction($reference) { 
        return $this->request('GET', '/collections/status/' . $reference); 
    } 

    public function getCollections($page = 1) { 
        return $this->request('GET', '/collections?page=' . $page); 
    } 
    public function getAccounts() { 
        // Get all accounts (each includes availableBalance & currentBalance) 
        return $this->request('GET', '/accounts'); 
    } 

    public function getBalance() { 
        // Fetch all accounts and sum the available balances 
        $response = $this->getAccounts(); 
        
        if (isset($response['status']) && $response['status'] === true && isset($response['data'])) { 
            $data = $response['data']; 
            
            // If data is a list of accounts 
            if (is_array($data) && isset($data[0])) { 
                $total_balance = 0; 
                foreach ($data as $account) { 
                    $total_balance += floatval($account['availableBalance'] ?? $account['currentBalance'] ?? 0); 
                } 
                return [ 
                    'status' => true, 
                    'data' => [ 
                        'availableBalance' => $total_balance, 
                        'accounts' => $data 
                    ] 
                ]; 
            } 
            
            // If data is a single account object 
            if (isset($data['availableBalance']) || isset($data['currentBalance'])) { 
                return $response; 
            } 
        } 
        
        return $response; 
    } 
} 
?>

